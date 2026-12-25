// Against DWSIM 9.0.5 (M7 step 14, criteria 1 and 6), on
// testdata/m7_dwsim.json, written by hand on Windows by
// tools/gen_m7_dwsim.py: step 0's depropanizer by DWSIM's
// Naphtali–Sandholm at 1e-10, its 8-stage absorber, and its shortcut
// column, each compared by state with reflux on DWSIM's constants and kᵢⱼ
// (testdata/m7_dwsim/components).
//
// DWSIM's Peng-Robinson takes Ωa = 0.45724 and Ωb = 0.0778 (M3), so reflux
// is run twice: its own PR, whose differences are recorded as numbers that
// can't grow, and a PR on DWSIM's rounded constants, which leaves only
// DWSIM's ideal-gas enthalpy, integrated approximately (M4), and its
// convergence.
import columns
import components
import flash
import flowsheet
import json2
import math
import os
import reactors
import thermo

const fixture = os.join_path(@VMODROOT, 'testdata', 'm7_dwsim.json')
const dwsim_components = os.join_path(@VMODROOT, 'testdata', 'm7_dwsim', 'components')

fn field(m map[string]json2.Any, key string) json2.Any {
	return m[key] or { panic('no ${key}') }
}

fn floats(a json2.Any) []f64 {
	return a.as_array().map(it.f64())
}

fn part(name string) map[string]json2.Any {
	raw := (json2.decode[json2.Any](os.read_file(fixture) or { panic(err) }) or { panic(err) }).as_map()
	return field(raw, name).as_map()
}

fn kij_of(name string) [][]f64 {
	raw := (json2.decode[json2.Any](os.read_file(fixture) or { panic(err) }) or { panic(err) }).as_map()
	return field(field(raw, 'kij').as_map(), name).as_array().map(floats(it))
}

const cas_of = {
	'Methane':   '74-82-8'
	'Ethane':    '74-84-0'
	'Propane':   '74-98-6'
	'N-butane':  '106-97-8'
	'N-pentane': '109-66-0'
	'N-decane':  '124-18-5'
	'N-octane':  '111-65-9'
	'N-heptane': '142-82-5'
}

// fluid is PR on DWSIM's constants and kᵢⱼ, with its rounded Ωa and Ωb if
// rounded.
fn fluid(comps []string, kij [][]f64, rounded bool) !thermo.Fluid {
	db := components.open(components.data_root(), [dwsim_components])!
	cas := comps.map(cas_of[it] or { panic(it) })
	mut overrides := []components.Kij{}
	for i in 0 .. comps.len {
		for j in i + 1 .. comps.len {
			if kij[i][j] != 0.0 {
				overrides << components.Kij{
					cas1: cas[i]
					cas2: cas[j]
					k:    kij[i][j]
				}
			}
		}
	}
	fl := db.fluid(.pr, cas, kij: false, overrides: overrides)!
	if !rounded {
		return fl
	}
	m := fl.helmholtz()!
	if m is thermo.Cubic {
		c := m as thermo.Cubic
		r := thermo.Cubic{
			...c
			ac: c.comps.map(0.45724 * thermo.r_gas * thermo.r_gas * it.tc * it.tc / it.pc)
			b:  c.comps.map(0.0778 * thermo.r_gas * it.tc / it.pc)
		}
		return thermo.new_fluid(r, fl.ideal)!
	}
	return error('not a cubic')
}

fn feed(fl thermo.Fluid, name string, stage int, t f64, p f64, flows []f64) !columns.Feed {
	mut total := 0.0
	for f in flows {
		total += f
	}
	r := flash.pt(fl.model, t, p, flows.map(it / total))!
	mut h := 0.0
	for ph in r.phases {
		h += ph.fraction * total * fl.props(ph.state).h
	}
	return columns.Feed{
		name:  name
		stage: stage
		flows: flows
		h:     h
		p:     p
	}
}

// Gaps are the worst differences over a column's stages: |ΔT| (K), |Δx|,
// and each flow's over the feeds'.
struct Gaps {
	t    f64
	x    f64
	flow f64
}

fn gaps(col columns.Column, sol columns.Solution, prof []json2.Any, fref f64) Gaps {
	mut g := Gaps{}
	for j in 0 .. col.n {
		s := prof[j].as_map()
		mut lt := 0.0
		mut vt := 0.0
		for k in 0 .. col.c {
			lt += sol.x[col.l_at(j, k)]
			vt += sol.x[col.v_at(j, k)]
		}
		xs := floats(field(s, 'x'))
		mut dx := 0.0
		for k in 0 .. col.c {
			dx = math.max(dx, math.abs(sol.x[col.l_at(j, k)] / lt - xs[k]))
		}
		// DWSIM's condenser stage has no vapour out (its total condenser's
		// distillate is the liquid's), where reflux's incipient vapour is the
		// condenser's: the liquid's flow is compared there.
		dl := math.abs(lt - field(s, 'l').f64())
		dv := if j == 0 { 0.0 } else { math.abs(vt - field(s, 'v').f64()) }
		g = Gaps{
			t:    math.max(g.t, math.abs(sol.x[col.t_at(j)] - field(s, 't').f64()))
			x:    math.max(g.x, dx)
			flow: math.max(g.flow, math.max(dl, dv) / fref)
		}
	}
	return g
}

fn depropanizer(rounded bool) !(columns.Column, columns.Solution) {
	c := part('column')
	comps := field(c, 'comps').as_array().map(it.str())
	fl := fluid(comps, kij_of('column'), rounded)!
	f := field(c, 'feed').as_map()
	z := floats(field(f, 'z'))
	total := field(f, 'f').f64()
	p := field(f, 'p').f64()
	col := columns.new_column(fl, columns.Config{
		stages:    field(c, 'stages').int()
		condenser: .total
		reboiler:  .partial
		feeds:     [feed(fl, 'feed', field(c, 'feed_stage').int(), field(f, 't').f64(), p, z.map(it * total))!]
		pressure:  columns.Pressure{
			top: p
		}
		specs:     ['reflux_ratio = ${field(c, 'reflux').f64()}',
			'bottoms.F = ${field(c, 'bottoms').f64()} mol/s']
	})!
	return col, col.solve()!
}

// The depropanizer: reflux's PR against DWSIM's by state, every T, x and
// flow, and the duties (measured: T 6.74 mK, x 3.71e-5, flows 2.54e-5 of
// the feed, duties 1.2e-4). On DWSIM's rounded constants the gaps shrink to
// its ideal-gas enthalpy's, integrated approximately (M4: 1e-5 to 5e-5 of a
// duty), and its convergence's: T 0.122 mK, x 1.93e-6, flows 1.52e-5, duties
// 5.2e-5. Each bound a little above what was measured, and can't grow.
fn test_the_depropanizer() {
	c := part('column')
	prof := field(c, 'profile').as_array()
	for rounded in [false, true] {
		col, sol := depropanizer(rounded)!
		g := gaps(col, sol, prof, 100.0)
		qc := -sol.checked.condenser_duty / 1e3
		qr := sol.checked.reboiler_duty / 1e3
		dqc := math.abs(qc - field(c, 'condenser_duty').f64()) / qc
		dqr := math.abs(qr + field(c, 'reboiler_duty').f64()) / qr
		println('depropanizer, ${if rounded { 'rounded' } else { 'exact' }} PR: T ${g.t:.2e} K, x ${g.x:.2e}, flows ${g.flow:.2e}, Qc ${dqc:.2e}, Qr ${dqr:.2e}')
		if rounded {
			assert g.t <= 1.3e-4 && g.x <= 2.1e-6 && g.flow <= 1.6e-5 && dqc <= 5.5e-5 && dqr <= 5e-5, '${g}'
		} else {
			assert g.t <= 7e-3 && g.x <= 3.9e-5 && g.flow <= 2.7e-5 && dqc <= 1.1e-4 && dqr <= 1.3e-4, '${g}'
		}
	}
}

// The absorber, the same way (measured: T 1.15 mK, x 6.1e-6, flows 3.5e-6
// of the feeds; on DWSIM's rounded constants T 0.446 mK, x 5.2e-7, flows
// 4.3e-7, its heat of absorption's T its ideal-gas enthalpy's).
fn test_the_absorber() {
	c := part('absorber')
	comps := field(c, 'comps').as_array().map(it.str())
	prof := field(c, 'profile').as_array()
	lean := field(c, 'lean').as_map()
	rich := field(c, 'rich').as_map()
	for rounded in [false, true] {
		fl := fluid(comps, kij_of('absorber'), rounded)!
		p := field(lean, 'p').f64()
		lf := field(lean, 'f').f64()
		rf := field(rich, 'f').f64()
		col := columns.new_column(fl, columns.Config{
			stages:    field(c, 'stages').int()
			condenser: .none
			reboiler:  .none
			feeds:     [
				feed(fl, 'lean', 1, field(lean, 't').f64(), p, floats(field(lean, 'z')).map(it * lf))!,
				feed(fl, 'rich', field(c, 'stages').int(), field(rich, 't').f64(), p, floats(field(rich,
					'z')).map(it * rf))!,
			]
			pressure:  columns.Pressure{
				top: p
			}
		})!
		sol := col.solve()!
		g := gaps(col, sol, prof, lf + rf)
		println('absorber, ${if rounded { 'rounded' } else { 'exact' }} PR: T ${g.t:.2e} K, x ${g.x:.2e}, flows ${g.flow:.2e}')
		if rounded {
			assert g.t <= 4.7e-4 && g.x <= 5.5e-7 && g.flow <= 4.6e-7, '${g}'
		} else {
			assert g.t <= 1.2e-3 && g.x <= 6.4e-6 && g.flow <= 3.7e-6, '${g}'
		}
	}
}

// The shortcut column (criterion 1). DWSIM's ShortcutColumn.vb takes α as
// K(i)/K(HK) from its K values at the feed's own T and P (recorded with its
// answer), N by Eduljee's fit of Gilliland, Y = 0.75(1 − X^0.5668) (step 0),
// and the feed stage as Fenske's stripping stages scaled by N/N_min, not
// Kirkbride's. On DWSIM's α and products, reflux's Fenske, Underwood and
// those two rules give DWSIM's numbers, to Underwood's θ, which DWSIM
// minimises (θ's equation squared) to 1e-7. reflux's own design differs by
// its α, the geometric mean of the top's and the bottom's (D4), by
// Molokanov's fit and by Kirkbride's rule: recorded, numbers that can't grow.
fn test_the_shortcut() {
	c := part('shortcut')
	comps := field(c, 'comps').as_array().map(it.str())
	f := field(c, 'feed').as_map()
	z := floats(field(f, 'z'))
	k := floats(field(c, 'k'))
	alpha := k.map(it / k[2])
	xd := floats(field(field(c, 'dist').as_map(), 'z'))
	xb := floats(field(field(c, 'bott').as_map(), 'z'))
	r := field(c, 'reflux').f64()
	// q: DWSIM's feed is subcooled (its liquid fraction 1), and for that its
	// q is the thermal one, (h_dew − h_F)/(h_dew − h_bub), from its own
	// enthalpies: here PR's on DWSIM's rounded constants.
	assert field(c, 'q').f64() == 1.0
	rf := fluid(comps, kij_of('column'), true)!
	pf := field(f, 'p').f64()
	h_at := fn [rf, z] (r flash.FlashResult) f64 {
		mut h := 0.0
		for ph in r.phases {
			h += ph.fraction * rf.props(ph.state).h
		}
		return h
	}
	hb := h_at(flash.pvf(rf.model, pf, 0.0, z)!)
	hd := h_at(flash.pvf(rf.model, pf, 1.0, z)!)
	hf := h_at(flash.pt(rf.model, field(f, 't').f64(), pf, z)!)
	q := (hd - hf) / (hd - hb)
	n_min := math.log((xd[1] / xd[2]) * (xb[2] / xb[1])) / math.log(alpha[1])
	theta := columns.underwood_root(alpha, z, q, alpha[2], alpha[1])!
	mut sum := 0.0
	for i in 0 .. z.len {
		sum += alpha[i] * xd[i] / (alpha[i] - theta)
	}
	r_min := sum - 1.0
	x := (r - r_min) / (r + 1.0)
	y := 0.75 * (1.0 - math.pow(x, 0.5668))
	n := (y + n_min) / (1.0 - y)
	ofs := math.log(z[1] / z[2] * xb[2] / xb[1]) / math.log(alpha[1]) * n / n_min
	d := [math.abs(n_min - field(c, 'n_min').f64()) / n_min,
		math.abs(r_min - field(c, 'r_min').f64()) / r_min, math.abs(n - field(c, 'n').f64()) / n,
		math.abs(ofs - field(c, 'feed_stage').f64()) / ofs]
	println("on DWSIM's α, q ${q}: N_min ${d[0]:.2e}, R_min ${d[1]:.2e}, N ${d[2]:.2e}, feed stage ${d[3]:.2e}")
	assert d[0] <= 1e-13, 'N_min ${d[0]}'
	// R_min measured 1.84e-6 off, N and the feed stage 5.7e-7: DWSIM's θ is a
	// minimum of its equation squared, found to 1e-7, and its q from its own
	// enthalpies, its ideal gas's integrated approximately (M4).
	assert d[1] <= 2e-6 && d[2] <= 1e-6 && d[3] <= 1e-6, '${d}'
	// reflux's own design, on the recoveries DWSIM's products have.
	fl := fluid(comps, kij_of('column'), false)!
	total := field(f, 'f').f64()
	feeds := z.map(it * total)
	dist := floats(field(field(c, 'dist').as_map(), 'flows'))
	fd := feed(fl, 'feed', 1, field(f, 't').f64(), field(f, 'p').f64(), feeds)!
	s := columns.shortcut(fl, feeds, fd.h, columns.ShortcutSpec{
		light_key:    1
		heavy_key:    2
		lk_recovery:  dist[1] / feeds[1]
		hk_recovery:  dist[2] / feeds[2]
		reflux_ratio: r
		pressure:     field(f, 'p').f64()
		condenser:    .total
	})!
	own := [math.abs(s.n_min - field(c, 'n_min').f64()) / field(c, 'n_min').f64(),
		math.abs(s.r_min - field(c, 'r_min').f64()) / field(c, 'r_min').f64(),
		math.abs(s.n - field(c, 'n').f64()) / field(c, 'n').f64()]
	println("reflux's own: N_min ${own[0]:.3f}, R_min ${own[1]:.3f}, N ${own[2]:.3f} off; α ${s.alpha[1]:.4f} against ${alpha[1]:.4f}")
	assert own[0] <= 0.12 && own[1] <= 0.21 && own[2] <= 0.22, '${own}'
}

// The heat exchanger (criterion 12), by state: reflux's exchanger test case
// in DWSIM's, by UA and by the hot outlet's T.
// - Given the hot outlet's T, the duty agrees to 8.5e-6 and the cold
//   outlet to 0.43 mK (0.35 mK on DWSIM's rounded constants): the two
//   liquids' enthalpies, DWSIM's ideal gas integrated approximately (M4).
// - Given UA, DWSIM's outlets satisfy Q = UA·LMTD over the whole exchanger,
//   where reflux's UA sums its zones along the curves, each liquid's Cp
//   varying with T: 0.14% more duty. At DWSIM's duty, reflux's outlets are
//   DWSIM's to 0.81 mK and their whole LMTD gives DWSIM's UA to 1.05e-5.
fn test_the_exchanger() {
	c := part('exchanger')
	comps := field(c, 'comps').as_array().map(it.str())
	hot := field(c, 'hot').as_map()
	cold := field(c, 'cold').as_map()
	fl := fluid(comps, kij_of('exchanger'), false)!
	h := flowsheet.feed_tp(fl, floats(field(hot, 'z')).map(it * field(hot, 'f').f64()), field(hot,
		't').f64(), field(hot, 'p').f64())!
	k := flowsheet.feed_tp(fl, floats(field(cold, 'z')).map(it * field(cold, 'f').f64()), field(cold,
		't').f64(), field(cold, 'p').f64())!
	for a in field(c, 'cases').as_array() {
		cs := a.as_map()
		q := field(cs, 'q').f64() * 1e3
		th := field(field(cs, 'hot_out').as_map(), 't').f64()
		tc := field(field(cs, 'cold_out').as_map(), 't').f64()
		if field(cs, 'mode').str() == 'CalcBothTemp_UA' {
			ua := field(cs, 'value').f64()
			o := flowsheet.new_heat_exchanger('x', mode: .ua, value: ua)!.calculate(fl, [
				h,
				k,
			])!
			r := o.exchanger or { panic('no result') }
			dq := math.abs(r.duty - q) / q
			println("by UA: duty ${dq:.2e} more than DWSIM's")
			assert dq <= 1.5e-3
			// At DWSIM's duty: its outlets, and the whole LMTD's UA.
			d := flowsheet.new_heat_exchanger('x', mode: .duty, value: q)!.calculate(fl, [
				h,
				k,
			])!
			dth := math.abs(d.outlets[0].t - th)
			dtc := math.abs(d.outlets[1].t - tc)
			t1 := h.t - d.outlets[1].t
			t2 := d.outlets[0].t - k.t
			lmtd := (t1 - t2) / math.log(t1 / t2)
			dua := math.abs(q / lmtd - ua) / ua
			println('at its duty: hot out ${dth:.2e} K, cold out ${dtc:.2e} K, Q/LMTD ${dua:.2e} from its UA')
			assert dth <= 1e-3 && dtc <= 1e-3 && dua <= 1.2e-5
		} else {
			o := flowsheet.new_heat_exchanger('x',
				mode:  .hot_outlet_t
				value: field(cs, 'value').f64()
			)!.calculate(fl,
				[h, k])!
			r := o.exchanger or { panic('no result') }
			dq := math.abs(r.duty - q) / q
			dtc := math.abs(o.outlets[1].t - tc)
			println('by the hot outlet: duty ${dq:.2e}, cold out ${dtc:.2e} K')
			assert dq <= 1e-5 && dtc <= 5e-4
		}
	}
}

// CAT 1 (D18), the owner's DWSIM file against testdata/flowsheets/cat1.toml:
// each unit's duty and the reformer's outlet, each gap a number that can't
// grow (measured, in kW: preheaters 3e-4 and 0, reformer −0.081, fuel cell
// +0.294, afterburner −0.050).
// - The reformer: DWSIM's Gibbs reactor (IPOPT) loses 3.48e-4 mol/s of
//   carbon, mostly as CO, and its H2 and water are 6e-4 and 4.7e-4 mol/s off
//   reflux's equilibrium, its solvers agreeing only to 1e-3 (M9). Its syngas
//   priced in reflux's enthalpies is 0.122 kW above reflux's; the other
//   −0.041 kW is DWSIM's data, water's ideal-gas Cp its eq. 16 where
//   reflux's file has eq. 107, 72 J/mol apart at 1000 K (M9), on the 3 mol/s
//   of steam in and the 1.65 out.
// - The fuel cell: DWSIM's syngas brings 4.5e-4 mol/s more H2 to burn at
//   75%, about 0.11 kW, and its 2.5 mol/s of water formed 2.5 × 72 J/mol,
//   0.18 kW more.
fn test_cat1() {
	c := part('cat1')
	l := flowsheet.load(os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'cat1.toml'),
		makers: reactors.makers()
	)!
	sol := l.solve()!
	duties := field(c, 'duties_kw').as_map()
	pairs := {
		'preheater':     'REFORMER PREHEATER'
		'reformer':      'REFORMER'
		'oxygen heater': 'OXYGEN PREHEATER'
		'fuel cell':     'FUEL CELL'
		'afterburner':   'AFTERBURNER'
	}
	for name, tag in pairs {
		u := sol.units.filter(it.name == name)[0]
		mut q := 0.0
		for e in u.energy {
			q += e.rate
		}
		dw := field(duties, tag).f64()
		println('${name}: reflux ${q / 1e3:.4f} kW, DWSIM ${dw:.4f} kW, ${q / 1e3 - dw:+.4f}')
		bound := {
			'preheater':     5e-4
			'reformer':      0.085
			'oxygen heater': 1e-4
			'fuel cell':     0.30
			'afterburner':   0.055
		}
		assert math.abs(q / 1e3 - dw) <= bound[name] or { 0.0 }, name
	}
	syn := field(field(c, 'streams').as_map(), 'REFORMER OVERHEAD').as_map()
	flows := floats(field(syn, 'flows'))
	carbon := flows[0] + flows[4] + flows[5]
	println('DWSIM syngas carbon ${carbon}, lost ${1.0 - carbon}; reflux syngas ${sol.streams['syngas'].flows}')
	// DWSIM's syngas in reflux's order (methane, water, hydrogen, CO, CO2,
	// oxygen), its enthalpy at the reformer's T and P against reflux's own.
	dw := [flows[0], flows[1], flows[3], flows[4], flows[5], flows[2]]
	syngas := sol.streams['syngas']
	at := flowsheet.feed_tp(l.fluid, dw, syngas.t, syngas.p)!
	dh := (at.h * at.total() - syngas.h * syngas.total()) / 1e3
	println("reformer: DWSIM's syngas in reflux ${dh:+.4f} kW from reflux's")
	rq := sol.units.filter(it.name == 'reformer')[0].energy[0].rate / 1e3
	gap := field(duties, 'REFORMER').f64() - rq
	assert math.abs(gap - dh) <= 0.045, 'the data part ${gap - dh}'
	assert 1.0 - carbon >= 3e-4
}
