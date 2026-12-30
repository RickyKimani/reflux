// Petroleum cuts and distillation curves (M16's steps 9 and 10, criterion 4), against
// testdata/m16_cuts.json (tools/gen_m16_cuts.py): published figures, mpmath's and
// DWSIM's, then against the hydrocarbons reflux has, whose deviations are numbers that
// can't grow.
import components
import json2
import math
import os
import thermo

struct CutFixtures {
	published    CutPublished
	dwsim_d86    CutDwsimD86
	cuts         []CutCase
	curves       []CutCurve
	hydrocarbons CutHydrocarbons
}

struct CutPublished {
	fractions []CutFraction
	d86       []CutD86Row
}

struct CutFraction {
	name string
	tb_f f64     @[json: 'Tb_F']
	api  string  @[json: 'API']
	m    string  @[json: 'M']
	mm   string  @[json: 'M_measured']
	tc   ?string @[json: 'Tc_F']
	pc   ?string @[json: 'Pc_psia']
}

struct CutD86Row {
	distilled f64
	d86       string @[json: 'D86_C']
	tbp       string @[json: 'TBP_C']
}

struct CutDwsimD86 {
	d86 []f64 @[json: 'D86']
	tbp []f64 @[json: 'TBP']
}

struct CutCase {
	tb     f64 @[json: 'Tb']
	sg     f64 @[json: 'SG']
	watson f64
	m      f64 @[json: 'M']
	tc     f64 @[json: 'Tc']
	pc     f64 @[json: 'Pc']
	omega  f64
	cp     [][]f64 @[json: 'Cp']
	dwsim  CutDwsim
}

struct CutDwsim {
	m     f64 @[json: 'M']
	tc    f64 @[json: 'Tc']
	pc    f64 @[json: 'Pc']
	omega f64
}

struct CutCurve {
	kind      string
	distilled []f64
	t         []f64 @[json: 'T']
	sg        f64   @[json: 'SG']
	n         int
	curve     [][]f64
	watson    f64
	tb        []f64 @[json: 'Tb']
	cut_sg    []f64 @[json: 'cut_SG']
	m         []f64 @[json: 'M']
	mass      []f64
	mole      []f64
	whole_m   f64 @[json: 'whole_M']
}

struct CutHydrocarbons {
	used     [][]string
	left_out [][]string
}

fn cut_fixtures() CutFixtures {
	text := os.read_file(os.join_path(@VMODROOT, 'testdata', 'm16_cuts.json')) or { panic(err) }
	return json2.decode[CutFixtures](text) or { panic(err) }
}

fn cut_off(got f64, want f64) f64 {
	return math.abs(got / want - 1.0)
}

fn cut_curve(c CutCurve) !components.Assay {
	return components.cut_up(
		name:         'oil'
		kind:         components.curve_kinds[c.kind] or { return error(c.kind) }
		distilled:    c.distilled
		temperatures: c.t
		sg:           c.sg
		cuts:         c.n
	)!
}

// Each formula at 30 digits, and DWSIM's own functions. DWSIM's ω takes the vapour
// pressure's equation above a reduced boiling point of 0.8 too, where Kesler and Lee's
// has a fit of its own, so its two heaviest aren't compared.
fn test_estimates_are_mpmaths_and_dwsims() {
	f := cut_fixtures()
	mut worst, mut dwsim, mut switched := 0.0, 0.0, 0
	for c in f.cuts {
		got := components.characterise(name: 'c', tb: c.tb, sg: c.sg)!
		for x in [
			cut_off(got.watson, c.watson),
			cut_off(got.mw * 1e3, c.m),
			cut_off(got.tc, c.tc),
			cut_off(got.pc, c.pc),
		] {
			assert x <= 1e-14, '${c.tb} ${c.sg}: ${x}'
			worst = math.max(worst, x)
		}
		// ω is a difference of terms its own size, and Cp's correction divides by it.
		assert math.abs(got.omega - c.omega) <= 2e-14, '${c.tb}: ${got.omega - c.omega}'
		for row in c.cp {
			cp := got.cp[0] + got.cp[1] * row[0] + got.cp[2] * row[0] * row[0]
			assert cut_off(cp, row[1]) <= 1e-12, '${c.tb} at ${row[0]} K: ${cut_off(cp, row[1])}'
		}
		assert got.estimated == ['mw', 'tc', 'pc', 'omega']
		assert got.outside == []string{}
		for x in [
			cut_off(got.mw * 1e3, c.dwsim.m),
			cut_off(got.tc, c.dwsim.tc),
			cut_off(got.pc, c.dwsim.pc),
		] {
			dwsim = math.max(dwsim, x)
		}
		if c.tb / c.tc <= 0.8 {
			assert math.abs(got.omega - c.dwsim.omega) <= 2e-14
		} else {
			switched++
			assert c.dwsim.omega > got.omega + 0.005
		}
	}
	assert switched == 2
	assert dwsim <= 1e-14
	println('mpmath ${worst:.1e}, DWSIM ${dwsim:.1e}')
}

// Nine fractions Lenoir and Hipkin measured, by Kesler and Lee's Tc and Pc as they're
// printed to 0.1 °F and 0.1 psi; their molar mass isn't the one reflux uses.
fn test_published_fractions() {
	f := cut_fixtures()
	mut held := 0
	mut mass := 0.0
	for x in f.published.fractions {
		tb := (x.tb_f + 459.67) / 1.8
		sg := components.sg_of_api(x.api.f64())
		c := components.characterise(name: x.name, tb: tb, sg: sg)!
		mass += cut_off(c.mw * 1e3, x.mm.f64())
		tc := x.tc or { continue }
		pc := x.pc or { continue }
		tc_f, pc_psia := c.tc * 1.8 - 459.67, c.pc / 6894.757293168
		assert math.abs(tc_f - tc.f64()) <= 0.11, '${x.name}: ${tc_f} against ${tc}'
		assert math.abs(pc_psia - pc.f64()) <= 0.11, '${x.name}: ${pc_psia} against ${pc}'
		held++
	}
	assert held == 8
	// Riazi and Daubert's molar mass from the measured one: the worst is the aromatic
	// naphtha's, 126 g/mol against 105.
	mean := mass / f.published.fractions.len
	assert mean <= 0.0587, mean.str()
	println('their molar mass within ${100 * mean:.2f}% on average')
}

// The API's method on Wauquier's example, to the figures it's printed to, but at 10%,
// printed 33.4 where the method gives 33.47; and as DWSIM has it.
fn test_d86_to_true_boiling_points() {
	f := cut_fixtures()
	rows := f.published.d86
	a := components.cut_up(
		name:         'oil'
		kind:         .d86
		distilled:    rows.map(it.distilled)
		temperatures: rows.map(it.d86.f64() + 273.15)
		sg:           0.74
		cuts:         4
	)!
	assert a.curve.len == rows.len + 1
	for i, r in rows {
		got := a.curve[i].t - 273.15
		bound := if r.distilled == 0.1 { 0.075 } else { 0.0501 }
		assert math.abs(got - r.tbp.f64()) <= bound, '${r.distilled}: ${got} against ${r.tbp}'
		assert cut_off(a.curve[i].t, f.dwsim_d86.tbp[i]) <= 1e-14
		assert a.curve[i].distilled == r.distilled
	}
	// Past 95%, the line through 90 and 95.
	n := a.curve.len
	assert a.curve[n - 1].distilled == 1.0
	assert cut_off(a.curve[n - 1].t, 2 * a.curve[n - 2].t - a.curve[n - 3].t) <= 1e-14
	assert a.notes == [
		"its D86 temperatures are turned into true boiling points by the API's method (Riazi and Daubert's)",
		'it carries on in a straight line past 95 %',
	]
}

// A curve cut up, against mpmath's quadrature; and put together again: the cuts' mean
// boiling point is the curve's, their densities add up to the whole's, and in cuts fine
// enough each one is on the curve.
fn test_curves_cut_up_and_put_together() {
	for c in cut_fixtures().curves {
		a := cut_curve(c)!
		assert a.cuts.len == c.n && a.curve.len == c.curve.len
		for i, p in c.curve {
			assert math.abs(a.curve[i].distilled - p[0]) <= 1e-15
			assert cut_off(a.curve[i].t, p[1]) <= 1e-14
		}
		assert cut_off(a.watson, c.watson) <= 1e-14
		assert cut_off(a.mw * 1e3, c.whole_m) <= 1e-13
		mut volume, mut mass, mut mole, mut mean := 0.0, 0.0, 0.0, 0.0
		for i, x in a.cuts {
			assert x.name == 'oil_${i + 1}' && x.assay == 'oil'
			assert cut_off(x.tb, c.tb[i]) <= 1e-13
			assert cut_off(x.sg, c.cut_sg[i]) <= 1e-13
			assert cut_off(x.mw * 1e3, c.m[i]) <= 1e-12
			assert cut_off(a.mass[i], c.mass[i]) <= 1e-13
			assert cut_off(a.mole[i], c.mole[i]) <= 1e-12
			assert cut_off(x.watson, a.watson) <= 1e-14
			mass += x.sg / c.n
			mole += a.mole[i]
			// Its share of the mass over its density is its share of the volume.
			volume += a.mass[i] * a.data.sg / x.sg
			mean += x.tb / c.n
		}
		assert cut_off(mass, c.sg) <= 1e-14
		assert cut_off(volume, 1.0) <= 1e-14
		assert cut_off(mole, 1.0) <= 1e-14
		mut area := 0.0
		for i in 1 .. a.curve.len {
			p, q := a.curve[i - 1], a.curve[i]
			area += (q.distilled - p.distilled) * (p.t + q.t) / 2
		}
		assert cut_off(mean, area) <= 1e-14
		// Fifty of them: each cut's mean is the curve at its middle, but in a cut the
		// curve bends in.
		fine := cut_curve(CutCurve{ ...c, n: 50 })!
		mut bends := 0
		for i, x in fine.cuts {
			v := (i + 0.5) / 50
			mut at := 0.0
			mut bent := false
			for j in 1 .. a.curve.len {
				p, q := a.curve[j - 1], a.curve[j]
				if v > p.distilled && v <= q.distilled {
					at = p.t + (q.t - p.t) * (v - p.distilled) / (q.distilled - p.distilled)
				}
				bent = bent || math.abs(q.distilled - v) < 0.01 - 1e-12
			}
			if bent {
				bends++
				assert math.abs(x.tb - at) <= 1.0
			} else {
				assert cut_off(x.tb, at) <= 1e-13
			}
		}
		assert bends <= a.curve.len
	}
}

fn cut_told(d components.CutData) string {
	components.characterise(d) or { return err.msg() }
	return ''
}

// What a cut says of itself: no fluid where its estimates give none, a warning beyond what
// they were made for, on its density as on its boiling point, and none where nothing is
// estimated; and its record names whose estimate each number is.
fn test_what_a_cut_says_of_itself() {
	told := cut_told(tb: 400.0, sg: 1.8)
	assert told.starts_with('no gas has the heat capacity its estimate gives, -'), told
	assert told.contains('a specific gravity of 1.8'), told
	heavy := components.characterise(tb: 700.0, sg: 0.99)!
	assert heavy.outside == [
		'its specific gravity is 0.99, and they were made for 0.63 to 0.973',
	]
	both := components.characterise(tb: 280.0, sg: 0.62)!
	assert both.outside.len == 2
	known := components.CutData{
		tb:    900.0
		sg:    0.99
		mw:    0.6
		tc:    1050.0
		pc:    8e5
		omega: 1.4
	}
	assert components.characterise(known)!.outside == []
	some := components.characterise(components.CutData{ ...known, mw: none })!
	assert some.outside.len == 2 && some.estimated == ['mw']
	assert some.record().sources == {
		'constants.mw':              'Riazi and Daubert 1987, from its boiling point and specific gravity'
		'correlations.ideal_gas_cp': 'Kesler and Lee 1976, from its boiling point and specific gravity'
	}
	r := heavy.record()
	for key in ['tc', 'pc', 'omega'] {
		assert r.sources['constants.${key}'].starts_with('Kesler and Lee 1976'), key
	}
	assert r.sources['constants.mw'].starts_with('Riazi and Daubert 1987')
	cp := r.correlations.ideal_gas_cp or { panic('no heat capacity') }
	assert cp.tmin == 200.0 && cp.tmax == 1000.0
}

fn curve_told(d components.CurveData) string {
	components.cut_up(d) or { return err.msg() }
	return ''
}

// A D86 curve measured over part of the way is turned into true boiling points only where
// it was measured, and one that isn't enough of a curve, or too flat for the method, is
// refused.
fn test_part_of_a_curve() {
	part := components.CurveData{
		name:         'oil'
		kind:         .d86
		distilled:    [0.05, 0.4, 0.75]
		temperatures: [350.0, 400.0, 440.0]
		sg:           0.75
		cuts:         3
	}
	a := components.cut_up(part)!
	assert a.curve.map(it.distilled) == [0.0, 0.1, 0.3, 0.5, 0.7, 1.0]
	t := a.curve.map(it.t)
	assert cut_off(t[0], t[1] - (t[2] - t[1]) / 0.2 * 0.1) <= 1e-14
	assert cut_off(t[5], t[4] + (t[4] - t[3]) / 0.2 * 0.3) <= 1e-14
	assert a.notes[1..] == ['it carries on in a straight line below 10 % and past 70 %']
	// All of it measured, what's past 95 % is left out.
	whole := components.cut_up(components.CurveData{
		...part
		distilled:    [0.0, 0.5, 1.0]
		temperatures: [350.0, 400.0, 480.0]
	})!
	assert whole.curve.len == 8 && whole.notes[1] == 'the method stops at 95 % distilled, so what was measured past it is left out'
	assert whole.notes[2] == 'it carries on in a straight line past 95 %'

	flat := curve_told(components.CurveData{
		...part
		distilled:    [0.0, 1.0]
		temperatures: [373.15, 373.15]
	})
	assert flat.starts_with("the API's method gives a true boiling point of 376."), flat
	assert flat.contains(' at 95 % distilled, below its 380.') && flat.contains('Leave out what was measured past 90 %'), flat
	few := curve_told(components.CurveData{
		...part
		distilled:    [0.35, 0.65]
		temperatures: [350.0, 400.0]
	})
	assert few.contains('fewer than two of those are within 35 % to 65 %'), few
	for kind in [components.CurveKind.tbp, .d86] {
		one := curve_told(components.CurveData{
			...part
			kind:         kind
			distilled:    [0.5]
			temperatures: [400.0]
		})
		assert one == 'a curve has at least two points', one
	}
}

struct CutDeviation {
mut:
	n     int
	sum   f64
	worst f64
	name  string
}

fn (mut d CutDeviation) add(x f64, name string) {
	d.n++
	d.sum += math.abs(x)
	if math.abs(x) > math.abs(d.worst) {
		d.worst = x
		d.name = name
	}
}

fn cut_note(mut dev map[string]CutDeviation, key string, x f64, name string) {
	mut d := dev[key]
	d.add(x, name)
	dev[key] = d
}

fn (d CutDeviation) mean() f64 {
	return d.sum / d.n
}

// CutLimit is how far an estimate is from the compounds' own, on average and at worst:
// measured, and never to grow.
struct CutLimit {
	what  string
	mean  f64
	worst f64
}

// The 141 hydrocarbons that boil at 300 K or above and whose own data agree with each
// other, each taken as if it were a cut. PR's vapour pressure on the estimates is what a
// flash rests on, so it's here beside them: the errors in Tc, Pc and ω mostly cancel in
// it. A short diene or alkyne is the worst for the heat capacity, and no oil's cut is one.
fn test_hydrocarbons_as_cuts() {
	limits := [
		CutLimit{'M', 0.0402, 0.259},
		CutLimit{'Tc', 0.0072, 0.0399},
		CutLimit{'Pc', 0.0432, 0.2131},
		CutLimit{'omega', 0.0302, 0.183},
		CutLimit{'Cp at 300 K', 0.0576, 0.3095},
		CutLimit{'Cp at 600 K', 0.0710, 0.7325},
		CutLimit{'Cp at 900 K', 0.0799, 0.9455},
		CutLimit{'Psat at Tb', 0.0074, 0.0708},
		CutLimit{'Psat at Tb - 50 K', 0.0280, 0.1411},
	]
	db := components.load_default()!
	mut dev := map[string]CutDeviation{}
	f := cut_fixtures()
	assert f.hydrocarbons.used.len == 141 && f.hydrocarbons.left_out.len == 39
	for h in f.hydrocarbons.used {
		r := db.find(h[0])!
		tb := r.constants.tb or { continue }
		sg := r.parameters.specific_gravity or { continue }
		c := components.characterise(name: 'c', tb: tb, sg: sg)!
		own := r.component()!
		cut_note(mut dev, 'M', c.mw / own.mw - 1, r.name)
		cut_note(mut dev, 'Tc', c.tc / own.tc - 1, r.name)
		cut_note(mut dev, 'Pc', c.pc / own.pc - 1, r.name)
		cut_note(mut dev, 'omega', c.omega - own.omega, r.name)
		gas, own_gas := c.record().ideal_gas()!, r.ideal_gas()!
		for t in [300.0, 600.0, 900.0] {
			cut_note(mut dev, 'Cp at ${t:.0f} K', gas.cp.cp(t) / own_gas.cp.cp(t) - 1, r.name)
		}
		pv := r.property('vapor_pressure')!
		cubic := thermo.new_cubic(.pr, [c.record().component()!])!
		for off in [0.0, 50.0] {
			t := tb - off
			if !pv.c.in_range(t) {
				continue
			}
			p := thermo.saturation_pressure(cubic, t)!
			key := if off == 0.0 { 'Psat at Tb' } else { 'Psat at Tb - 50 K' }
			cut_note(mut dev, key, p / pv.at(t).value - 1, r.name)
		}
	}
	for l in limits {
		d := dev[l.what]
		println('${l.what}: ${d.n}, mean ${d.mean():.4f}, worst ${d.worst:.4f} (${d.name})')
	}
	for l in limits {
		d := dev[l.what]
		assert d.mean() <= l.mean, l.what
		assert math.abs(d.worst) <= l.worst, l.what
	}
}
