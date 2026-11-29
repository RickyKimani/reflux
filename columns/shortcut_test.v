module columns

import components
import flash
import math
import os
import thermo
import x.json2

fn fug_cases() []map[string]json2.Any {
	raw := json2.decode[json2.Any](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm7_fug.json')) or {
		panic(err)
	}) or { panic(err) }
	return (raw.as_map()['cases'] or { panic('no cases') }).as_array().map(it.as_map())
}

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

// Criterion 1: each formula against mpmath's at 40 digits, from the same
// doubles, to 1e-13.
fn test_against_mpmath() {
	mut worst := map[string]f64{}
	for c in fug_cases() {
		name := field(c, 'name').str()
		alpha := floats(field(c, 'alpha'))
		feed := floats(field(c, 'feed'))
		q := field(c, 'q').f64()
		lk := field(c, 'lk').int()
		hk := field(c, 'hk').int()
		d_lk := field(c, 'd_lk').f64()
		d_hk := field(c, 'd_hk').f64()
		b_lk := feed[lk] - d_lk
		b_hk := feed[hk] - d_hk
		n_min := fenske_n_min(alpha[lk] / alpha[hk], d_lk, b_lk, d_hk, b_hk)!
		check_rel(mut worst, 'n_min', name, n_min, field(c, 'n_min').f64())
		d, b := total_reflux_split(alpha, feed, hk, d_hk, b_hk, n_min)
		for i, v in floats(field(c, 'd_total_reflux')) {
			check_rel(mut worst, 'd at total reflux', name, d[i], v)
		}
		for i, v in floats(field(c, 'b_total_reflux')) {
			check_rel(mut worst, 'b at total reflux', name, b[i], v)
		}
		uw := underwood(alpha, feed, q, lk, hk, d_lk, d_hk)!
		assert uw.distributing == ints(field(c, 'distributing')), name
		roots := floats(field(c, 'roots'))
		assert uw.roots.len == roots.len, name
		for k, v in roots {
			check_rel(mut worst, 'roots', name, uw.roots[k], v)
		}
		for i, v in floats(field(c, 'd_min')) {
			// A non-distributing component's d is its feed or 0 in both.
			check_rel(mut worst, 'd at minimum reflux', name, uw.d[i], v)
		}
		check_rel(mut worst, 'D at minimum reflux', name, uw.d_total, field(c, 'd_total_min').f64())
		check_rel(mut worst, 'V_min', name, uw.v_min, field(c, 'v_min').f64())
		check_rel(mut worst, 'R_min', name, uw.r_min, field(c, 'r_min').f64())
		factor := field(c, 'reflux_factor').f64()
		r := if factor != 0.0 { factor * uw.r_min } else { field(c, 'reflux_ratio').f64() }
		check_rel(mut worst, 'R', name, r, field(c, 'r').f64())
		x := (r - uw.r_min) / (r + 1.0)
		check_rel(mut worst, 'X', name, x, field(c, 'x').f64())
		y := molokanov(x)
		check_rel(mut worst, 'Y', name, y, field(c, 'y').f64())
		n := gilliland_stages(n_min, y)
		check_rel(mut worst, 'N', name, n, field(c, 'n').f64())
		dt := sum(d)
		bt := sum(b)
		ratio := kirkbride(feed[hk] / sum(feed), feed[lk] / sum(feed), b[lk] / bt, d[hk] / dt,
			bt, dt)
		check_rel(mut worst, 'Kirkbride', name, ratio, field(c, 'kirkbride').f64())
		n_rect := n * ratio / (1.0 + ratio)
		check_rel(mut worst, 'N_R', name, n_rect, field(c, 'n_rect').f64())
		check_rel(mut worst, 'N_S', name, n - n_rect, field(c, 'n_strip').f64())
	}
	// Measured, worst over the eight cases (relative): 1.3e-14 for a
	// distributing non-key's d at minimum reflux, from the second equation's
	// linear solve; 2.8e-15 for V_min, 2.7e-15 for d at total reflux; the
	// rest under 1e-15. Criterion 1 asks 1e-13.
	for k, v in worst {
		assert v <= 1e-13, '${k}: ${v}'
	}
}

fn check_rel(mut worst map[string]f64, what string, name string, got f64, want f64) {
	e := rel(got, want)
	assert e <= 1e-13, '${name} ${what}: ${got} against ${want} (${e:.2e})'
	if e > worst[what] {
		worst[what] = e
	}
}

// Liddle's (1968) fit of Gilliland's correlation for 0.01 < X < 0.90, as
// Wankat's Eq. (7-42b) prints it: his Example 7-3's check.
fn liddle(x f64) f64 {
	return 0.545827 - 0.591422 * x + 0.002743 / x
}

// Wankat, 3rd ed., Examples 7-1 to 7-3, to the digits printed: N_min 3.77,
// benzene's recovery 0.998 at total reflux, φ 0.5454, (L/D)min 0.636; N
// 5.65 by Liddle's fit (Eq. 7-42b, his check), where Molokanov's fit gives
// 5.60; Kirkbride's ratio 1.1898 and N_f 3.46 by his convention,
// (N_f − 1)/(N − N_f), with his N of 5.53.
fn test_wankat_7_1_to_7_3() {
	alpha := [2.25, 1.0, 0.21]
	feed := [40.0, 30.0, 30.0]
	n_min := fenske_n_min(1.0 / 0.21, 28.5, 1.5, 1.5, 28.5)!
	assert math.round(n_min * 100.0) / 100.0 == 3.77
	d, _ := total_reflux_split(alpha, feed, 2, 1.5, 28.5, n_min)
	assert math.round(d[0] / 40.0 * 1000.0) / 1000.0 == 0.998
	uw := underwood(alpha, feed, 0.0, 1, 2, 28.5, 1.5)!
	assert uw.roots.len == 1
	assert math.round(uw.roots[0] * 1e4) / 1e4 == 0.5454
	assert math.round(uw.r_min * 1000.0) / 1000.0 == 0.636
	// Benzene doesn't distribute at minimum reflux (his Case A agrees).
	assert uw.distributing == [1, 2]
	x := (2.0 - 0.636) / 3.0
	assert math.round(x * 1000.0) / 1000.0 == 0.455
	assert math.round(gilliland_stages(3.77, liddle(x)) * 100.0) / 100.0 == 5.65
	// Molokanov's, beside it: 5.5989 from the unrounded N_min and R_min.
	n_molokanov := gilliland_stages(n_min, molokanov((2.0 - uw.r_min) / 3.0))
	assert math.abs(n_molokanov - 5.5989) < 1e-4
	ratio := kirkbride(0.3, 0.3, 1.5 / 30.08, 1.5 / 69.92, 30.08, 69.92)
	assert math.round(ratio * 1e4) / 1e4 == 1.1898
	nf := (ratio * 5.53 + 1.0) / (1.0 + ratio)
	assert math.round(nf * 100.0) / 100.0 == 3.46
}

// Seader, Henley and Roper, 3rd ed., Examples 9.2 and 9.5 to 9.7, to the
// digits printed.
fn test_seader_9_2_and_9_5_to_9_7() {
	// 9.2: α_m = (2.08·1.44)^½ = 1.73, N_min 8.88, from the printed x's.
	am := math.sqrt(2.08 * 1.44)
	assert math.round(am * 100.0) / 100.0 == 1.73
	for a in [am, 1.73] {
		n := fenske_n_min(a, 0.9445, 0.0147, 0.0278, 0.0563)!
		assert math.round(n * 100.0) / 100.0 == 8.88
	}
	// 9.5: the two roots 1.04504 and 0.78014, n-pentane distributing at
	// 2.56 lbmol/h, D 469.56, (L∞)min 219.8, from its table's α's and z's.
	z := [0.0137, 0.5113, 0.0411, 0.0171, 0.0262, 0.0446, 0.3106, 0.0354]
	alpha := [2.43, 1.93, 1.00, 0.765, 0.362, 0.164, 0.0720, 0.0362]
	uw := underwood(alpha, z.map(it * 876.3), 0.8666, 1, 2, 442.0, 13.0)!
	assert uw.distributing == [1, 2, 3]
	assert math.round(uw.roots[0] * 1e5) / 1e5 == 1.04504
	assert math.round(uw.roots[1] * 1e5) / 1e5 == 0.78014
	assert math.round(uw.d[3] * 100.0) / 100.0 == 2.56
	assert math.round(uw.d_total * 100.0) / 100.0 == 469.56
	assert math.round((uw.v_min - uw.d_total) * 10.0) / 10.0 == 219.8
	// 9.6: Molokanov's fit (the book's (9-34)) at X = 0.182: Y 0.476,
	// N = 17.85 from N_min 8.88 and the rounded Y.
	y := molokanov(0.182)
	assert math.round(y * 1000.0) / 1000.0 == 0.476
	assert math.round(gilliland_stages(8.88, 0.476) * 100.0) / 100.0 == 17.85
	// 9.7: Kirkbride's N_R/N_S 0.445, N_R 5.63 of 18.27 stages.
	ratio := kirkbride(0.0411, 0.5112, 0.0147, 0.0278, 408.5, 467.8)
	assert math.round(ratio * 1000.0) / 1000.0 == 0.445
	assert math.round(0.445 / 1.445 * 18.27 * 100.0) / 100.0 == 5.63
}

fn test_formula_refusals() {
	if _ := fenske_n_min(0.9, 1, 1, 1, 1) {
		assert false, 'keys out of order'
	}
	if _ := fenske_n_min(2.0, 1, 1, 0, 1) {
		assert false, 'a key in one product'
	}
	if _ := fenske_n_min(2.0, 1, 2, 1, 1) {
		assert false, 'the light key split no better than the heavy'
	}
	if _ := underwood([1.0, 2.0], [1.0, 1.0], 1.0, 0, 1, 0.9, 0.1) {
		assert false, 'keys out of order'
	}
	if _ := underwood([2.0, 2.0, 1.0], [1.0, 1.0, 1.0], 1.0, 0, 2, 0.9, 0.1) {
		assert false, 'two components of one α'
	}
	// Molokanov's limits: Y → 1 as X → 0, Y = 0 at X = 1.
	assert molokanov(1.0) == 0.0
	assert molokanov(1e-12) > 0.9999
}

fn depropanizer() (thermo.Fluid, []f64, f64) {
	db := components.load_default() or { panic(err) }
	fluid := db.fluid(.pr, ['74-84-0', '74-98-6', '106-97-8', '109-66-0']) or { panic(err) }
	feed := [10.0, 30.0, 50.0, 10.0]
	r := flash.pt(fluid.model, 320.0, 1.5e6, feed.map(it / 100.0)) or { panic(err) }
	mut h := 0.0
	for ph in r.phases {
		h += ph.fraction * 100.0 * fluid.props(ph.state).h
	}
	return fluid, feed, h
}

const depropanizer_spec = ShortcutSpec{
	light_key:     1
	heavy_key:     2
	lk_recovery:   0.99
	hk_recovery:   0.02
	reflux_factor: 1.3
	pressure:      1.5e6
	condenser:     .total
}

// A PR depropanizer: the design is its own α's under the formulas, the α's
// are the products' as designed, and the products are the feed.
fn test_shortcut_on_pr() {
	fluid, feed, h := depropanizer()
	s := shortcut(fluid, feed, h, depropanizer_spec)!
	// The formulas on its own α's give its numbers, the keys' flows made as
	// shortcut makes them.
	d_lk := 0.99 * feed[1]
	d_hk := 0.02 * feed[2]
	assert s.n_min == fenske_n_min(s.alpha[1] / s.alpha[2], d_lk, feed[1] - d_lk, d_hk,
		feed[2] - d_hk)!
	uw := underwood(s.alpha, feed, s.q, 1, 2, d_lk, d_hk)!
	assert uw.r_min == s.r_min
	assert s.r == 1.3 * s.r_min
	assert s.n == gilliland_stages(s.n_min, molokanov((s.r - s.r_min) / (s.r + 1.0)))
	assert math.abs(s.n_rect + s.n_strip - s.n) <= 1e-13 * s.n
	// The α's are the geometric mean of the products' bubble points', to
	// the 1e-13 of the feed the distribution settled to.
	top := flash.pvf(fluid.model, 1.5e6, 0.0, normalised(s.distillate))!
	bottom := flash.pvf(fluid.model, 1.5e6, 0.0, normalised(s.bottoms))!
	kt := k_values(top)
	kb := k_values(bottom)
	for i in 0 .. 4 {
		a := math.sqrt(kt[i] / kt[2] * kb[i] / kb[2])
		assert rel(a, s.alpha[i]) <= 1e-10, 'α ${i}'
		assert math.abs(s.distillate[i] + s.bottoms[i] - feed[i]) <= 1e-13 * feed[i]
	}
	assert math.abs(top.t - s.t_top) <= 1e-9 && math.abs(bottom.t - s.t_bottom) <= 1e-9
	// A liquid feed, at 320 K below its bubble point at 15 bar.
	assert s.q > 1.0
	// The light key's α over the heavy's rises from bottom to top.
	assert s.alpha_top[1] > s.alpha[1] && s.alpha[1] > s.alpha_bottom[1]
	assert s.condenser_duty < 0.0 && s.reboiler_duty > 0.0
	assert s.feed_stage >= 2 && s.feed_stage <= int(s.n) + 1
	// A partial condenser's distillate is a vapour at its dew point.
	p := shortcut(fluid, feed, h, ShortcutSpec{ ...depropanizer_spec, condenser: .partial })!
	assert p.t_top > s.t_top
	// A given R, not a factor.
	g := shortcut(fluid, feed, h, ShortcutSpec{
		...depropanizer_spec
		reflux_factor: 0
		reflux_ratio:  2.0 * s.r_min
	})!
	assert rel(g.r, 2.0 * s.r_min) <= 1e-15 && g.n < s.n
}

// q is the feed's liquid fraction by its enthalpy: 1 for a feed at its own
// bubble point, 0 at its dew point, in between for a mixture of the two.
fn test_shortcut_q() {
	fluid, feed, _ := depropanizer()
	z := feed.map(it / 100.0)
	bub := flash.pvf(fluid.model, 1.5e6, 0.0, z)!
	dew := flash.pvf(fluid.model, 1.5e6, 1.0, z)!
	h_bub := 100.0 * fluid.props(bub.phases[1].state).h
	h_dew := 100.0 * fluid.props(dew.phases[0].state).h
	for frac in [1.0, 0.0, 0.3] {
		h := frac * h_bub + (1.0 - frac) * h_dew
		s := shortcut(fluid, feed, h, depropanizer_spec)!
		assert math.abs(s.q - frac) <= 1e-12, '${frac}: q ${s.q}'
	}
}

fn test_shortcut_refusals() {
	fluid, feed, h := depropanizer()
	bad := [
		ShortcutSpec{
			...depropanizer_spec
			heavy_key: 1
		},
		ShortcutSpec{
			...depropanizer_spec
			lk_recovery: 0.01
		},
		ShortcutSpec{
			...depropanizer_spec
			lk_recovery: 1.0
		},
		ShortcutSpec{
			...depropanizer_spec
			reflux_factor: 0.9
		},
		ShortcutSpec{
			...depropanizer_spec
			reflux_factor: 0
			reflux_ratio:  0.01
		},
		// Keys swapped: n-butane is not the lighter.
		ShortcutSpec{
			...depropanizer_spec
			light_key: 2
			heavy_key: 1
		},
	]
	for k, spec in bad {
		if _ := shortcut(fluid, feed, h, spec) {
			assert false, 'spec ${k} was designed'
		} else {
			assert err is ShortcutError, '${k}: ${err}'
		}
	}
	// A key not in the feed.
	if _ := shortcut(fluid, [10.0, 0.0, 50.0, 10.0], h, depropanizer_spec) {
		assert false
	}
}
