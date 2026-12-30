module columns

import columns.idealised
import flash
import math
import thermo

// Step 12's pieces alone: the continuation's shorter column and its
// stretched start, and an E row's rounding at denormal flows.

fn alpha_fluid() thermo.Fluid {
	return thermo.new_phase_fluid(idealised.Alpha{
		comps: idealised.components(2)
		alpha: [2.0, 1.0]
		a:     10.0
		b:     3000.0
		p_ref: 1e5
	}, idealised.gases(2, 30.0)) or { panic(err) }
}

fn case_config(stages int, specs []string) Config {
	return Config{
		stages:    stages
		condenser: .total
		reboiler:  .partial
		feeds:     [Feed{
			name:  'feed'
			stage: 9
			flows: [50.0, 50.0]
			h:     -2.0e6
			p:     1e5
		}]
		draws:     [Draw{
			name:     'side'
			stage:    15
			phase:    .liquid
			fraction: 0.1
		}]
		pressure:  Pressure{
			top:  1e5
			drop: 100.0
		}
		specs:     specs
	}
}

// shorter keeps the top, the bottom and every stage something enters or
// leaves, halves each run between them, and renumbers the feeds and draws;
// a drop becomes the bottom's pressure, so the top's and the bottom's are
// kept (a stage between is a drop or so off, for the start alone).
fn test_shorter() {
	c := case_config(30, ['reflux_ratio = 2', 'bottoms.F = 50 mol/s'])
	sh := shorter(c) or { panic('no shorter column') }
	assert sh.at[0] == 1 && sh.at.last() == 30
	assert 9 in sh.at && 15 in sh.at
	// Runs of 7, 5 and 14 stages between 1, 9, 15 and 30: 3, 2 and 7 kept.
	assert sh.config.stages == 4 + 3 + 2 + 7
	k := sh.at.index(9)
	assert sh.config.feeds[0].stage == k + 1
	assert sh.config.draws[0].stage == sh.at.index(15) + 1
	full := layout(c, ['c0', 'c1']) or { panic(err) }
	short := layout(sh.config, ['c0', 'c1']) or { panic(err) }
	assert short.p[0] == full.p[0] && short.p[1] == full.p[1]
	assert math.abs(short.p.last() - full.p.last()) <= 1e-9 * full.p.last()
	// A spec naming a stage can't move with it; nor can a column with no run
	// to halve shorten.
	assert shorter(case_config(30, ['reflux_ratio = 2', 'stage5.T = 350 K'])) == none
	assert shorter(Config{
		...case_config(30, [])
		stages: 16
		feeds:  [Feed{
			...case_config(30, []).feeds[0]
			stage: 2
		}]
		draws:  []
	}) != none
}

// stretched copies each fixed stage's variables to its own stage, and fills
// every other stage from the shorter's run around it.
fn test_stretched() {
	fl := alpha_fluid()
	c := case_config(30, ['reflux_ratio = 2', 'bottoms.F = 40 mol/s'])
	col := new_column(fl, c)!
	sh := shorter(c) or { panic('') }
	short := new_column(fl, sh.config)!
	sol := short.solve()!
	x, u := col.stretched(&short, sh, sol.x, sol.u)
	assert u == sol.u
	for s in fixed_stages(c) {
		k := sh.at.index(s)
		assert x[col.t_at(s - 1)] == sol.x[short.t_at(k)]
		assert x[col.l_at(s - 1, 0)] == sol.x[short.l_at(k, 0)]
	}
	for j in 0 .. col.n {
		assert x[col.t_at(j)] > 0.0 && x[col.l_at(j, 1)] > 0.0
	}
	// And the column solves from it.
	full := col.newton(x, u)!
	assert full.checked.lnf <= check_tol
}

// An E row's logs are rounded to ε of themselves for a normal flow, and to
// a denormal's last bit, 4.9e-324 of it, below 2.2e-308.
fn test_log_rounding() {
	assert log_rounding(1.0, 1e-300) == 1.0
	assert log_rounding(2.3e-308, 1.0) == 1.0
	r := log_rounding(1e-316, 1.0)
	// 4.94e-324 / (2.22e-16 · 1e-316) = 2.2e8.
	assert r > 2.2e8 && r < 2.3e8
	assert log_rounding(1.0, 1e-320) > log_rounding(1.0, 1e-316)
}

// fill_t gives each stage whose bubble point failed in D8's start a T linear
// between its nearest neighbours that have one, or the nearest's at an end.
fn test_fill_t() {
	col := new_column(alpha_fluid(), case_config(30, ['reflux_ratio = 2', 'bottoms.F = 50 mol/s']))!
	mut ts := [0.0, 300.0, 0.0, 0.0, 330.0, 0.0]
	col.fill_t(mut ts)!
	assert ts == [300.0, 300.0, 310.0, 320.0, 330.0, 330.0]
	mut none_ := [0.0, 0.0]
	col.fill_t(mut none_) or { return }
	assert false, 'no T at all was filled'
}

// stretched fills each run between fixed stages with the shorter's
// interior stages of that run in order, the one whose liquid differs least
// from the next stage's repeated: where a long column is pinched.
fn test_stretched_repeats_the_pinch() {
	fl := alpha_fluid()
	c := case_config(30, ['reflux_ratio = 2', 'bottoms.F = 40 mol/s'])
	col := new_column(fl, c)!
	sh := shorter(c) or { panic('') }
	short := new_column(fl, sh.config)!
	sol := short.solve()!
	x, _ := col.stretched(&short, sh, sol.x, sol.u)
	// Each run between fixed stages (1, 9, 15, 30): its stages the
	// shorter's interior ones in order, the pinch repeated.
	fixed := fixed_stages(c)
	mut off_first := 0
	for q in 0 .. fixed.len - 1 {
		a := sh.at.index(fixed[q])
		b := sh.at.index(fixed[q + 1])
		run := fixed[q + 1] - fixed[q] - 1
		if b - a - 1 == 0 {
			continue
		}
		mut pinch := a + 1
		for k in a + 1 .. b {
			if short.liquid_change(sol.x, k) < short.liquid_change(sol.x, pinch) {
				pinch = k
			}
		}
		if pinch != a + 1 {
			off_first++
		}
		mut want := []f64{}
		for k in a + 1 .. b {
			for _ in 0 .. if k == pinch { run - (b - a - 1) + 1 } else { 1 } {
				want << sol.x[short.t_at(k)]
			}
		}
		got := []f64{len: run, init: x[col.t_at(fixed[q] + index)]}
		assert got == want, 'the run below stage ${fixed[q]}'
	}
	// A pinch that isn't its run's first stage, so the choice is seen.
	assert off_first > 0
}

// D8 as amended in step 12: a boil-up ratio gives R as (rb·B + the feeds'
// vapour)/D − 1, the feeds' vapour counted.
fn test_the_starts_reflux_from_a_boilup() {
	fl := alpha_fluid()
	// A feed half vapour: its enthalpy between its liquid's and its
	// vapour's at its stage's T.
	mut c := case_config(20, ['boilup_ratio = 1.5', 'bottoms.F = 40 mol/s'])
	c = Config{
		...c
		draws: []
		feeds: [Feed{
			...c.feeds[0]
			h: -1.0e6
		}]
	}
	col := new_column(fl, c)!
	feeds := col.feed_states()!
	kf := []f64{len: col.c, init: 1.0}
	d, _, r := col.top_and_reflux(feeds, kf)
	mut vfeed := 0.0
	for f in feeds {
		vfeed += (1.0 - f.q) * f.total
	}
	assert vfeed > 1.0, 'the feed has no vapour: ${feeds}'
	assert math.abs(r - ((1.5 * 40.0 + vfeed) / d - 1.0)) <= 1e-12 * r
}

// D8's linear-T start (as amended in step 12): T linear from the top
// product's bubble point (its dew point at a partial condenser, midway at a
// mixed one) to the bottoms', the products' start's ends; each component's flows from its
// balances at constant K there, vᵢⱼ = KᵢⱼVⱼ/Lⱼ·lᵢⱼ with K at the stage's own
// T and V and L by constant molar overflow from the reflux and the boil-up
// (the feeds' vapour counted: the feed here is part vapour), so every
// stage's M rows hold at the start.
fn test_the_linear_t_start() {
	fl := alpha_fluid()
	for cond in [Condenser.total, .partial, .partial_mixed] {
		specs := if cond == .partial_mixed {
			['reflux_ratio = 2', 'vapour.F = 10 mol/s', 'bottoms.F = 40 mol/s']
		} else {
			['reflux_ratio = 2', 'bottoms.F = 40 mol/s']
		}
		base := case_config(20, specs)
		c := Config{
			...base
			condenser: cond
			draws:     []
			feeds:     [Feed{
				...base.feeds[0]
				h: -1.0e6
			}]
		}
		col := new_column(fl, c)!
		n := col.n
		xp, _ := col.start()!
		x, u := col.start_as(.linear_t)!
		t0 := x[col.t_at(0)]
		tn := x[col.t_at(n - 1)]
		assert tn == xp[col.t_at(n - 1)]
		if cond == .total {
			assert t0 == xp[col.t_at(0)]
		} else {
			lp := xp[col.l_at(0, 0)..col.l_at(0, 0) + col.c]
			dew := flash.pvf(fl.model, col.p[0], 1.0, col.full(lp.map(it / sum(lp))))!
			want := if cond == .partial { dew.t } else { 0.5 * (xp[col.t_at(0)] + dew.t) }
			assert t0 == want && t0 > xp[col.t_at(0)]
		}
		for j in 0 .. n {
			want := t0 + (tn - t0) * f64(j) / f64(n - 1)
			assert math.abs(x[col.t_at(j)] - want) <= 1e-12 * tn
		}
		// K at each stage's T and the products' start's phases there, the
		// flows the products' start's.
		feeds := col.feed_states()!
		assert feeds[0].q < 0.9
		d, _, r := col.top_and_reflux(feeds, col.feed_k(feeds)!)
		ls, vs := col.cmo_flows(feeds, r * d, r * d + d - (1.0 - feeds[0].q) * feeds[0].total)
		for j in 0 .. n {
			lp := xp[col.l_at(j, 0)..col.l_at(j, 0) + col.c]
			vp := xp[col.v_at(j, 0)..col.v_at(j, 0) + col.c]
			k := col.k_ratios(j, x[col.t_at(j)], lp.map(it / sum(lp)), vp.map(it / sum(vp)))!
			for q in 0 .. col.c {
				s := if col.incipient(j) { k[q] } else { k[q] * vs[j] / ls[j] }
				got := x[col.v_at(j, q)] / x[col.l_at(j, q)]
				assert math.abs(got - s) <= 1e-12 * s, 'stage ${j + 1}, component ${q}'
			}
		}
		f, _ := col.rows(x, u)!
		for j in 0 .. n {
			for k in 0 .. col.c {
				assert math.abs(f[col.offsets[j] + k]) <= 1e-12, 'stage ${j + 1}, component ${k}'
			}
		}
		// And it solves from there.
		sol := col.solve(start: .linear_t, second_start: false)!
		assert sol.checked.lnf <= check_tol
	}
}

// D8's products from two specs by a balance on one component (Wankat's 7D3
// in step 13): a mole fraction with that component's flow in the same
// product, F = n/x, or in the other, F = (fed − n)/x; none with a draw.
fn test_the_top_by_balance() {
	fl := alpha_fluid()
	base := case_config(20, [])
	for specs, want in {
		'distillate.x[c0] = 0.9|bottoms.n[c0] = 0.05*feeds.n[c0]':    (50.0 - 2.5) / 0.9
		'distillate.x[c0] = 0.9|distillate.n[c0] = 0.95*feeds.n[c0]': 47.5 / 0.9
		'bottoms.x[c0] = 0.04|distillate.n[c0] = 0.95*feeds.n[c0]':   100.0 - 2.5 / 0.04
		'reflux_ratio = 2|distillate.x[c0] = 0.9':                    0.0
		// The feeds' total as well as a component's.
		'distillate.x[c0] = 0.9|bottoms.n[c0] = 0.025*feeds.F':       (50.0 - 2.5) / 0.9
		// Only a spec whose side is the name itself fixes it.
		'distillate.x[c0] = 0.9|2*bottoms.n[c0] = 0.1*feeds.n[c0]':   0.0
		// Its x and n must be of one component.
		'distillate.x[c0] = 0.9|bottoms.n[c1] = 0.5*feeds.n[c1]':     0.0
		// A balance putting D outside (0, F) isn't taken.
		'distillate.x[c0] = 0.1|bottoms.n[c0] = 0.05*feeds.n[c0]':    0.0
	} {
		col := new_column(fl, Config{
			...base
			draws: []
			specs: specs.split('|')
		})!
		got := col.top_by_balance()
		assert math.abs(got - want) <= 1e-12 * 100.0, '${specs}: ${got}, not ${want}'
		if want > 0.0 {
			feeds := col.feed_states()!
			d, _, _ := col.top_and_reflux(feeds, []f64{len: col.c, init: 1.0})
			assert d == got
		}
	}
	with_draw := new_column(fl, Config{
		...base
		specs: ['distillate.x[c0] = 0.9', 'bottoms.n[c0] = 0.05*feeds.n[c0]']
	})!
	assert with_draw.top_by_balance() == 0.0
}

// fixed_by_specs takes only a spec whose one side is a name alone and whose
// other side has no name but the feeds'.
fn test_what_specs_fix() {
	fl := alpha_fluid()
	base := Config{
		...case_config(20, [])
		draws: []
	}
	fixes := fn [fl, base] (specs []string) !map[string]f64 {
		col := new_column(fl, Config{
			...base
			specs: specs
		})!
		mut out := map[string]f64{}
		for i, v in col.fixed_by_specs() {
			out[col.specs.slot_name(i)] = v
		}
		return out
	}
	got := fixes(['reflux_ratio = 2', 'bottoms.n[c0] = 0.05*feeds.n[c0]'])!
	assert got.len == 2 && got['reflux_ratio'] == 2.0
	assert math.abs(got['bottoms.n[c0]'] - 2.5) <= 1e-15
	assert fixes(['2*bottoms.n[c0] = 0.1*feeds.n[c0]', 'reflux_ratio*distillate.F = 90 mol/s'])!.len == 0
	assert fixes(['distillate.x[c0] = bottoms.x[c0] + 0.85', 'reflux_ratio*distillate.F = 90 mol/s'])!.len == 0
}

// The walk itself, at either end of a column, however easily the column is solved without
// it: the answer is the same. A column with both ends, or two specs or none, has no such
// way in.
fn test_the_way_from_an_easier_specification() {
	for reboiled in [true, false] {
		config := Config{
			stages:    8
			condenser: if reboiled { Condenser.none } else { .total }
			reboiler:  if reboiled { Reboiler.partial } else { .none }
			feeds:     [
				Feed{
					name:  'feed'
					stage: if reboiled { 1 } else { 8 }
					flows: [50.0, 50.0]
					h:     if reboiled { -2.0e6 } else { 0.6e6 }
					p:     1e5
				},
			]
			pressure:  Pressure{
				top: 1e5
			}
			specs:     [if reboiled { 'bottoms.F = 30 mol/s' } else { 'distillate.F = 25 mol/s' }]
		}
		col := new_column(alpha_fluid(), config)!
		want := col.solve_from(.products, SolveParams{})!
		got := col.from_an_easier_spec(SolveParams{})!
		assert got.method.ends_with(if reboiled { 'boilup_ratio = 1' } else { 'reflux_ratio = 2' })
		assert got.fallback == 'nothing reached its spec from its own start'
		for q in 0 .. want.x.len {
			assert math.abs(got.x[q] - want.x[q]) <= 1e-9 * math.abs(want.x[q])
		}
		for specs in [[]string{}, ['stage3.T = 300 K', 'bottoms.F = 30 mol/s']] {
			other := Column{
				...col
				config: Config{
					...config
					specs: specs
				}
			}
			other.from_an_easier_spec(SolveParams{}) or { continue }
			assert false, '${specs}'
		}
	}
	both := new_column(alpha_fluid(), case_config(20, ['reflux_ratio = 2', 'bottoms.F = 50 mol/s']))!
	both.from_an_easier_spec(SolveParams{}) or { return }
	assert false
}
