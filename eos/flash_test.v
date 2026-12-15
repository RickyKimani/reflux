// Internal test (module eos): every model of steps 1 to 4 behind the flash
// (M12 step 5, criterion 6). Each model's fluids go through the PT flash on
// a grid of states, and from each answer through PH, PS, TV and UV (where
// the model has F(T, V)) and the vapour-fraction flashes, back to the same
// state. Each answer is checked from scratch: every phase on its root of
// lower G, fugacities equal, the balances, and no composition below any
// phase's tangent plane by a scan. Each phase passes the generic battery.
// The outcomes are counted, as numbers that can't grow.
module eos

import components
import flash
import math
import numeric
import os
import thermo

// EosFluid is a model's fluid for the flashes, with its Model where it has
// F(T, V), for TV and UV.
struct EosFluid {
	name  string
	fluid thermo.Fluid
	helm  ?thermo.Model
	z     []f64
	ts    []f64
	ps    []f64
}

fn eos_db() !components.Database {
	return components.open(components.data_root(), [])!
}

fn records_of(db components.Database, names []string) !([]thermo.Component, []thermo.IdealGas) {
	mut comps := []thermo.Component{}
	mut ideal := []thermo.IdealGas{}
	for name in names {
		r := db.find(name)!
		comps << r.component()!
		ideal << r.ideal_gas()!
	}
	return comps, ideal
}

// cpa_table4 is Kontogeorgis et al.'s Part 1 Table 4 row in its units
// (b in L/mol, a₀ in bar·L²/mol², ε in bar·L/mol, β×10³), as SI and ε/R.
fn cpa_table4(comp thermo.Component, b f64, a0 f64, c1 f64, eps f64, beta f64, s Sites) CpaComponent {
	return CpaComponent{
		comp:  comp
		a0:    a0 * 0.1
		b:     b * 1e-3
		c1:    c1
		assoc: AssocComponent{s, eps * 100.0 / thermo.r_gas, beta * 1e-3}
	}
}

// cpa_inert is an inert compound by Table A2's Tcm, Pcm (bar) and m.
fn cpa_inert(comp thermo.Component, tcm f64, pcm f64, m f64) CpaComponent {
	r := thermo.r_gas
	return CpaComponent{
		comp: comp
		a0:   0.42748 * r * r * tcm * tcm / (pcm * 1e5)
		b:    0.08664 * r * tcm / (pcm * 1e5)
		c1:   m
	}
}

fn saft(comp thermo.Component, m f64, sigma f64, eps f64, eps_ab f64, kappa f64) PcSaftComponent {
	return PcSaftComponent{
		comp:  comp
		m:     m
		sigma: sigma
		eps:   eps
		assoc: if kappa > 0.0 {
			AssocComponent{scheme(.s2b), eps_ab, kappa}
		} else {
			AssocComponent{}
		}
	}
}

fn grid(a f64, b f64, n int) []f64 {
	return []f64{len: n, init: a + (b - a) * f64(index) / f64(n - 1)}
}

// sample is a grid's ends and middle: the states test_every_flash runs by
// default, a few minutes under tcc. REFLUX_EOS_SWEEP=1 runs every state of
// every grid, the sweep (criterion 6), about an hour under tcc: run it
// under gcc -prod.
// scan_steps is the TPD scan's steps across a binary (a tenth of it across
// each edge of a ternary): 1/100 by default, 1/400 in the sweep.
fn scan_steps() int {
	return if os.getenv('REFLUX_EOS_SWEEP') != '' { 400 } else { 100 }
}

fn sample(a []f64) []f64 {
	if a.len <= 3 {
		return a.clone()
	}
	return [a[0], a[a.len / 2], a[a.len - 1]]
}

fn eos_fluids() ![]EosFluid {
	db := eos_db()!
	mut out := []EosFluid{}
	// LKP: a light gas and a heavy liquid, Plöcker's kᵢⱼ 1.
	{
		comps, ideal := records_of(db, ['methane', 'propane', 'n-decane'])!
		m := &Lkp{
			...lkp(comps, [])!
		}
		out << EosFluid{'LKP methane–propane–n-decane', thermo.new_phase_fluid(m, ideal)!, none, [
			0.5,
			0.3,
			0.2,
		], grid(250.0, 550.0, 7), [1e5, 5e5, 2e6, 5e6]}
	}
	{
		comps, ideal := records_of(db, ['n-pentane'])!
		m := &Lkp{
			...lkp(comps, [])!
		}
		out << EosFluid{'LKP n-pentane', thermo.new_phase_fluid(m, ideal)!, none, [1.0], grid(250.0,
			500.0, 6), [1e5, 1e6, 5e6]}
	}
	// CPA: Kontogeorgis et al.'s water (4C), methanol (2B) and n-hexane.
	{
		comps, ideal := records_of(db, ['water', 'n-hexane'])!
		w := cpa_table4(comps[0], 0.0145, 1.2277, 0.6736, 166.55, 69.2, scheme(.s4c))
		h := cpa_inert(comps[1], 522.32, 34.874, 0.85348)
		m := &Cpa{
			...cpa([w, h], [], .cr1, [])!
		}
		out << EosFluid{'CPA water–n-hexane', thermo.new_fluid(m, ideal)!, thermo.Model(m), [
			0.5,
			0.5,
		], grid(300.0,
			500.0, 9), [1e5, 5e5, 2e6, 1e7]}
	}
	{
		comps, ideal := records_of(db, ['water', 'methanol'])!
		w := cpa_table4(comps[0], 0.0145, 1.2277, 0.6736, 166.55, 69.2, scheme(.s4c))
		me := cpa_table4(comps[1], 0.0309, 4.0531, 0.4310, 245.91, 16.1, scheme(.s2b))
		m := &Cpa{
			...cpa([w, me], [CpaPair{0, 1, constant(-0.09)}], .cr1, [])!
		}
		out << EosFluid{'CPA water–methanol', thermo.new_fluid(m, ideal)!, thermo.Model(m), [
			0.6,
			0.4,
		], grid(330.0,
			420.0, 10), [1e5, 3e5]}
	}
	{
		comps, ideal := records_of(db, ['water'])!
		w := cpa_table4(comps[0], 0.0145, 1.2277, 0.6736, 166.55, 69.2, scheme(.s4c))
		m := &Cpa{
			...cpa([w], [], .cr1, [])!
		}
		out << EosFluid{'CPA water', thermo.new_fluid(m, ideal)!, thermo.Model(m), [1.0], grid(300.0, 600.0, 7), [
			1e5,
			1e6,
			1e7,
		]}
	}
	// PC-SAFT: Gross and Sadowski's records, their 2002 kᵢⱼ.
	{
		comps, ideal := records_of(db, ['methane', 'n-decane'])!
		m := &PcSaft{
			...pcsaft([saft(comps[0], 1.0, 3.7039, 150.03, 0.0, 0.0),
				saft(comps[1], 4.6627, 3.8384, 243.87, 0.0, 0.0)], [], [])!
		}
		out << EosFluid{'PC-SAFT methane–n-decane', thermo.new_fluid(m, ideal)!, thermo.Model(m), [
			0.6,
			0.4,
		], grid(300.0,
			550.0, 6), [1e6, 5e6, 1e7, 2e7]}
	}
	{
		comps, ideal := records_of(db, ['methanol', 'cyclohexane'])!
		m := &PcSaft{
			...pcsaft([saft(comps[0], 1.5255, 3.2300, 188.90, 2899.5, 0.035176),
				saft(comps[1], 2.5303, 3.8499, 278.11, 0.0, 0.0)], [
				PcSaftPair{0, 1, constant(0.051)},
			], [])!
		}
		out << EosFluid{'PC-SAFT methanol–cyclohexane', thermo.new_fluid(m, ideal)!, thermo.Model(m), [
			0.5,
			0.5,
		], grid(280.0,
			360.0, 9), [1e5, 5e5]}
	}
	{
		comps, ideal := records_of(db, ['water', '1-pentanol'])!
		m := &PcSaft{
			...pcsaft([saft(comps[0], 1.0656, 3.0007, 366.51, 2500.7, 0.034868),
				saft(comps[1], 3.6260, 3.4508, 247.28, 2252.1, 0.010319)], [
				PcSaftPair{0, 1, constant(0.016)},
			], [])!
		}
		out << EosFluid{'PC-SAFT water–1-pentanol', thermo.new_fluid(m, ideal)!, thermo.Model(m), [
			0.7,
			0.3,
		], grid(300.0,
			420.0, 7), [1e5, 5e5]}
	}
	{
		comps, ideal := records_of(db, ['n-decane'])!
		m := &PcSaft{
			...pcsaft([saft(comps[0], 4.6627, 3.8384, 243.87, 0.0, 0.0)], [], [])!
		}
		out << EosFluid{'PC-SAFT n-decane', thermo.new_fluid(m, ideal)!, thermo.Model(m), [1.0], grid(300.0, 600.0,
			7), [1e4, 1e5, 1e6]}
	}
	return out
}

// tpd_scan is the least tangent-plane distance from phase x over a scan
// of compositions: scan_steps() across a binary and the ends' 1e-6, a tenth
// as many across a ternary's edges, each trial on its root of lower G.
fn tpd_scan(pm thermo.PhaseModel, t f64, p f64, x []f64, lnphi []f64) !f64 {
	nc := x.len
	steps := scan_steps()
	mut trials := [][]f64{}
	if nc == 2 {
		for k in 1 .. steps {
			a := f64(k) / f64(steps)
			trials << [a, 1.0 - a]
		}
		trials << [1e-6, 1.0 - 1e-6]
		trials << [1.0 - 1e-6, 1e-6]
	} else if nc == 3 {
		s := steps / 10
		for a in 0 .. s + 1 {
			for b in 0 .. s + 1 - a {
				trials << [f64(a) / f64(s), f64(b) / f64(s), f64(s - a - b) / f64(s)].map(math.max(it,
					1e-12))
			}
		}
	}
	mut least := 0.0
	for w in trials {
		s := pm.phase(t, p, w, .stable)!
		mut d := 0.0
		for i in 0 .. nc {
			d += w[i] * (math.log(w[i]) + s.ln_phi[i] - math.log(x[i]) - lnphi[i])
		}
		least = math.min(least, d)
	}
	return least
}

// check_answer checks a flash's answer from scratch: each phase on a root
// whose G is the least to 1e-10 RT (at a saturation point the two roots'
// G are equal, so either), its fugacities, the balance, and a TPD scan.
fn check_answer(pm thermo.PhaseModel, r flash.FlashResult, at string) ! {
	nc := r.z.len
	mut sts := []thermo.State{}
	for ph in r.phases {
		least := pm.phase(r.t, r.p, ph.state.n, .stable)!
		mut on := ?thermo.State(none)
		for root in [thermo.Root.liquid, .vapor] {
			st := pm.phase(r.t, r.p, ph.state.n, root) or { continue }
			if math.abs(st.v / ph.state.v - 1.0) <= 1e-10 {
				on = st
			}
		}
		st := on or { return error('${at}: a phase on neither root') }
		nt := numeric.sum(st.n)
		mut dg := 0.0
		for i in 0 .. nc {
			dg += st.n[i] / nt * (st.ln_phi[i] - least.ln_phi[i])
		}
		assert dg <= 1e-10, '${at}: a phase ${dg} RT above its root of lower G'
		sts << st
	}
	mut total := 0.0
	for ph in r.phases {
		total += ph.fraction
		assert ph.fraction > 0.0, at
	}
	assert math.abs(total - 1.0) <= 1e-14, at
	for i in 0 .. nc {
		mut z := 0.0
		for k, ph in r.phases {
			z += ph.fraction * ph.state.n[i]
			if k > 0 && r.z[i] > 0.0 {
				a := r.phases[0].state.n
				f := math.log(ph.state.n[i]) + sts[k].ln_phi[i] - math.log(a[i]) - sts[0].ln_phi[i]
				assert math.abs(f) <= 1e-10, '${at}: ln f of ${i} in phase ${k}: ${f}'
			}
		}
		assert math.abs(z - r.z[i]) <= 1e-12, '${at}: the balance of ${i}'
	}
	if nc > 1 {
		for k, ph in r.phases {
			d := tpd_scan(pm, r.t, r.p, ph.state.n, sts[k].ln_phi)!
			assert d >= -1e-9, '${at}: phase ${k} has a TPD of ${d}'
		}
	}
}

// battery is criterion 6's generic checks on one phase: ln φ's composition
// derivatives symmetric and Gibbs–Duhem; Σnᵢ ln φᵢ = Gʳ/RT; Σnᵢ ∂ln φᵢ/∂T =
// −Hʳ/RT² and Σnᵢ ∂ln φᵢ/∂P = Vʳ/RT (the Maxwell relations of Gʳ); ∂ln φᵢ
// in T and P against central differences; Cp − Cv = −T(∂V/∂T)²(∂P/∂V);
// and, for a Model, F's second derivatives against differences of its
// first. Returns the worst relative differences, for the println.
fn battery(pm thermo.PhaseModel, helm ?thermo.Model, st thermo.State, at string) ![]f64 {
	nc := st.n.len
	r := thermo.r_gas
	t, p := st.t, st.p
	d := pm.ln_phi_derivs(st)!
	res := pm.phase_residual(st)
	mut nt := 0.0
	for x in st.n {
		nt += x
	}
	mut worst := []f64{len: 4}
	for i in 0 .. nc {
		mut gd := 0.0
		mut gs := 0.0
		for j in 0 .. nc {
			a, b := d.dn[i * nc + j], d.dn[j * nc + i]
			assert math.abs(a - b) <= 1e-9 * math.max(1.0, math.abs(a)), '${at}: dn not symmetric'
			gd += st.n[j] * d.dn[j * nc + i]
			gs += math.abs(st.n[j] * d.dn[j * nc + i])
		}
		assert math.abs(gd) <= 1e-10 * math.max(1.0, gs), '${at}: Gibbs–Duhem ${gd}'
	}
	mut slnphi := 0.0
	mut sdt := 0.0
	mut sdp := 0.0
	for i in 0 .. nc {
		slnphi += st.n[i] * st.ln_phi[i]
		sdt += st.n[i] * d.dt[i]
		sdp += st.n[i] * d.dp[i]
	}
	gr := (res.h - t * res.s) / (r * t)
	assert math.abs(slnphi - gr) <= 1e-9 * math.max(1.0, math.abs(gr)), '${at}: Σn ln φ ${slnphi} against Gʳ/RT ${gr}'
	hr := -res.h / (r * t * t)
	assert math.abs(sdt - hr) <= 1e-9 * math.max(1.0 / t, math.abs(hr)), '${at}: Σn ∂ln φ/∂T ${sdt} against −Hʳ/RT² ${hr}'
	vr := (st.v - nt * r * t / p) / (r * t)
	assert math.abs(sdp - vr) <= 1e-9 * math.max(nt / p, math.abs(vr)), '${at}: Σn ∂ln φ/∂P ${sdp} against Vʳ/RT ${vr}'
	// ∂ln φ against central differences on the same root.
	root := if pm.phase_label(st) == .vapor { thermo.Root.vapor } else { thermo.Root.liquid }
	ht := 1e-5 * t
	hp := 1e-5 * p
	tp := pm.phase(t + ht, p, st.n, root)!
	tm := pm.phase(t - ht, p, st.n, root)!
	pp := pm.phase(t, p + hp, st.n, root)!
	pmm := pm.phase(t, p - hp, st.n, root)!
	for i in 0 .. nc {
		dt := (tp.ln_phi[i] - tm.ln_phi[i]) / (2.0 * ht)
		dp := (pp.ln_phi[i] - pmm.ln_phi[i]) / (2.0 * hp)
		et := math.abs(dt - d.dt[i]) / math.max(math.abs(d.dt[i]), 1e-3 / t)
		ep := math.abs(dp - d.dp[i]) / math.max(math.abs(d.dp[i]), 1e-3 / p)
		worst[0] = math.max(worst[0], math.max(et, ep))
	}
	// Cp − Cv, the ideal gas's nR included.
	lhs := res.cp - res.cv + nt * r
	rhs := -t * res.dv_dt * res.dv_dt * res.dp_dv
	worst[1] = math.abs(lhs - rhs) / math.abs(rhs)
	assert worst[1] <= 1e-9, '${at}: Cp − Cv ${lhs} against ${rhs}'
	if m := helm {
		v := st.v
		n := st.n
		f2 := m.residual2(t, v, n)
		hv := 1e-5 * v
		a := m.residual(t + ht, v, n)
		b := m.residual(t - ht, v, n)
		c := m.residual(t, v + hv, n)
		e := m.residual(t, v - hv, n)
		pairs := [[(a.f_t - b.f_t) / (2.0 * ht), f2.f_tt], [(c.f_v - e.f_v) / (2.0 * hv), f2.f_vv],
			[(a.f_v - b.f_v) / (2.0 * ht), f2.f_tv]]
		for q in pairs {
			worst[2] = math.max(worst[2], math.abs(q[0] - q[1]) / math.max(math.abs(q[1]), 1e-30))
		}
		for i in 0 .. nc {
			ftn := (a.f_n[i] - b.f_n[i]) / (2.0 * ht)
			fvn := (c.f_n[i] - e.f_n[i]) / (2.0 * hv)
			worst[2] = math.max(worst[2], math.abs(ftn - f2.f_tn[i]) / math.max(math.abs(f2.f_tn[i]),
				1e-3 / t))
			worst[2] = math.max(worst[2], math.abs(fvn - f2.f_vn[i]) / math.max(math.abs(f2.f_vn[i]),
				1e-3 / v))
		}
		assert worst[2] <= 1e-6, '${at}: F’s second derivatives against differences: ${worst[2]}'
	}
	assert worst[0] <= 1e-6, '${at}: ∂ln φ against differences: ${worst[0]}'
	return worst
}

// Outcomes counts a flash kind's answers and refusals over a fluid.
struct Outcomes {
mut:
	answered int
	refused  int
	moved    int // answered, but not back at the state it came from
	skipped  int // not run outside the sweep (UV but at the middle state)
}

fn (o Outcomes) str() string {
	return '${o.answered} answered, ${o.refused} refused, ${o.moved} elsewhere, ${o.skipped} skipped'
}

fn totals(fl thermo.Fluid, r flash.FlashResult) (f64, f64, f64, f64) {
	mut h, mut s, mut u, mut v := 0.0, 0.0, 0.0, 0.0
	for ph in r.phases {
		pr := fl.props(ph.state)
		h += ph.fraction * pr.h
		s += ph.fraction * pr.s
		u += ph.fraction * pr.u
		v += ph.fraction * ph.state.v
	}
	return h, s, u, v
}

// The outcomes, [answered, refused, elsewhere] for each fluid and flash,
// as numbers that can't grow (refused, elsewhere) or shrink (answered):
// the sample's, and the sweep's (REFLUX_EOS_SWEEP=1). Every refusal is
// printed with its reason. In the sample there's one kind left, three
// liquids, which D9 doesn't name: LKP's PH and PS at 5 MPa, whose searches
// meet them at 200 to 206 K. M12 step 15 took out the rest:
// - a trial phase below its own composition's floor, refusing the whole
//   stability test, now absent (flash/stability.v);
// - PH's and PS's start, half the feed's mean Tc, below LKP's Tr 0.3 of
//   its pseudo-critical T or PC-SAFT's floor, now moved up to a T with a
//   state (flash/ph.v);
// - UV's start, exp(ln 300) K, where the state is two liquids and a vapour
//   or a trace of vapour whose V(P) no double P meets, now a T above with
//   a TV flash; and a TV flash 1.3e-10 off V (CPA water–methanol), whose
//   Brent stopped a few ulps of ln P wide, now from the doubles between
//   (flash/tv.v).
// n-pentane's vapour fraction at 250 K: tcc's Newton stops at |F| =
// 2e-12, a line search that can't reduce it, and refuses; gcc's answers.
// "Elsewhere": PVF at one of the two temperatures a vapour fraction has
// near the critical locus (PC-SAFT methane–n-decane).
const sample_limits = {
	'LKP methane–propane–n-decane': {
		'PT':  [9, 0, 0]
		'PH':  [8, 1, 0]
		'PS':  [8, 1, 0]
		'TVF': [3, 0, 0]
		'PVF': [3, 0, 0]
	}
	'LKP n-pentane':                {
		'PT':         [9, 0, 0]
		'PH':         [9, 0, 0]
		'PS':         [9, 0, 0]
		'saturation': [1, 1, 0]
	}
	'CPA water–n-hexane':           {
		'PT': [9, 0, 0]
		'PH': [9, 0, 0]
		'PS': [9, 0, 0]
		'TV': [9, 0, 0]
		'UV': [1, 0, 0]
	}
	'CPA water–methanol':           {
		'PT': [6, 0, 0]
		'PH': [6, 0, 0]
		'PS': [6, 0, 0]
		'TV': [6, 0, 0]
		'UV': [1, 0, 0]
	}
	'CPA water':                    {
		'PT':         [9, 0, 0]
		'PH':         [9, 0, 0]
		'PS':         [9, 0, 0]
		'TV':         [9, 0, 0]
		'UV':         [1, 0, 0]
		'saturation': [3, 0, 0]
	}
	'PC-SAFT methane–n-decane':     {
		'PT':  [9, 0, 0]
		'PH':  [9, 0, 0]
		'PS':  [9, 0, 0]
		'TV':  [9, 0, 0]
		'UV':  [1, 0, 0]
		'TVF': [5, 0, 0]
		'PVF': [5, 0, 0]
	}
	'PC-SAFT methanol–cyclohexane': {
		'PT': [6, 0, 0]
		'PH': [6, 0, 0]
		'PS': [6, 0, 0]
		'TV': [6, 0, 0]
		'UV': [1, 0, 0]
	}
	'PC-SAFT water–1-pentanol':     {
		'PT':  [6, 0, 0]
		'PH':  [6, 0, 0]
		'PS':  [6, 0, 0]
		'TV':  [6, 0, 0]
		'UV':  [1, 0, 0]
		'TVF': [1, 0, 0]
		'PVF': [1, 0, 0]
	}
	'PC-SAFT n-decane':             {
		'PT':         [9, 0, 0]
		'PH':         [9, 0, 0]
		'PS':         [9, 0, 0]
		'TV':         [9, 0, 0]
		'UV':         [1, 0, 0]
		'saturation': [2, 0, 0]
	}
}

const sweep_limits = {
	'LKP methane–propane–n-decane': {
		'PT':  [28, 0, 0]
		'PH':  [21, 7, 0]
		'PS':  [23, 5, 0]
		'TVF': [16, 0, 0]
		'PVF': [16, 0, 0]
	}
	'LKP n-pentane':                {
		'PT':         [18, 0, 0]
		'PH':         [18, 0, 0]
		'PS':         [18, 0, 0]
		'saturation': [3, 1, 0] // 250 K: refused under tcc (|F| 2e-12), answered under gcc
	}
	'CPA water–n-hexane':           {
		'PT':  [36, 0, 0]
		'PH':  [36, 0, 0]
		'PS':  [36, 0, 0]
		'TV':  [36, 0, 0]
		'UV':  [13, 23, 0]
		'TVF': [3, 0, 0]
		'PVF': [3, 0, 0]
	}
	'CPA water–methanol':           {
		'PT':  [20, 0, 0]
		'PH':  [20, 0, 0]
		'PS':  [20, 0, 0]
		'TV':  [20, 0, 0]
		'UV':  [19, 1, 0]
		'TVF': [2, 0, 0]
		'PVF': [2, 0, 0]
	}
	'CPA water':                    {
		'PT':         [21, 0, 0]
		'PH':         [21, 0, 0]
		'PS':         [21, 0, 0]
		'TV':         [21, 0, 0]
		'UV':         [21, 0, 0]
		'saturation': [7, 0, 0]
	}
	'PC-SAFT methane–n-decane':     {
		'PT':  [24, 0, 0]
		'PH':  [16, 8, 0]
		'PS':  [20, 4, 0]
		'TV':  [24, 0, 0]
		'UV':  [24, 0, 0]
		'TVF': [18, 0, 0]
		'PVF': [18, 0, 1]
	}
	'PC-SAFT methanol–cyclohexane': {
		'PT':  [18, 0, 0]
		'PH':  [18, 0, 0]
		'PS':  [18, 0, 0]
		'TV':  [18, 0, 0]
		'UV':  [3, 15, 0]
		'TVF': [1, 0, 0]
		'PVF': [1, 0, 0]
	}
	'PC-SAFT water–1-pentanol':     {
		'PT':  [14, 0, 0]
		'PH':  [14, 0, 0]
		'PS':  [14, 0, 0]
		'TV':  [14, 0, 0]
		'UV':  [2, 12, 0]
		'TVF': [2, 0, 0]
		'PVF': [2, 0, 0]
	}
	'PC-SAFT n-decane':             {
		'PT':         [21, 0, 0]
		'PH':         [21, 0, 0]
		'PS':         [21, 0, 0]
		'TV':         [21, 0, 0]
		'UV':         [21, 0, 0]
		'saturation': [6, 0, 0]
	}
}

fn test_every_flash() {
	full := os.getenv('REFLUX_EOS_SWEEP') != ''
	mut summary := map[string]map[string]Outcomes{}
	mut worst := []f64{len: 4}
	mut phases := map[string]int{}
	for e in eos_fluids()! {
		pm := e.fluid.model
		mut o := map[string]Outcomes{}
		mut why := map[string]int{}
		ts := if full { e.ts } else { sample(e.ts) }
		ps := if full { e.ps } else { sample(e.ps) }
		for t in ts {
			for p in ps {
				at := '${e.name} at ${t} K, ${p} Pa'
				r := flash.pt(pm, t, p, e.z) or {
					assert err.msg() != '', at
					o['PT'].refused++
					why['PT: ${err.msg()}']++
					continue
				}
				o['PT'].answered++
				phases['${r.phases.len}']++
				check_answer(pm, r, at)!
				for ph in r.phases {
					w := battery(pm, e.helm, ph.state, '${at}, ${ph.label}')!
					for k in 0 .. 4 {
						worst[k] = math.max(worst[k], w[k])
					}
				}
				h, s, u, v := totals(e.fluid, r)
				// PH and PS: back to T.
				for kind in ['PH', 'PS'] {
					mut b := flash.FlashResult{}
					if kind == 'PH' {
						b = flash.ph(e.fluid, p, h, e.z) or {
							assert err.msg() != '', at
							o[kind].refused++
							why['${kind}: ${err.msg()}']++
							continue
						}
					} else {
						b = flash.ps(e.fluid, p, s, e.z) or {
							assert err.msg() != '', at
							o[kind].refused++
							why['${kind}: ${err.msg()}']++
							continue
						}
					}
					o[kind].answered++
					check_answer(pm, b, '${at}, ${kind}')!
					if math.abs(b.t / t - 1.0) > 1e-7 || b.phases.len != r.phases.len {
						o[kind].moved++
					}
				}
				// TV and UV, where the model has F(T, V).
				if m := e.helm {
					tvr := flash.tv(m, t, v, e.z) or {
						assert err.msg() != '', at
						o['TV'].refused++
						why['TV: ${err.msg()}']++
						flash.FlashResult{}
					}
					if tvr.phases.len > 0 {
						o['TV'].answered++
						check_answer(pm, tvr, '${at}, TV')!
						if math.abs(tvr.p / p - 1.0) > 1e-5 || tvr.phases.len != r.phases.len {
							o['TV'].moved++
						}
					}
					// UV's search tries a TV flash at each T it reaches, and on
					// an associating mixture where a T reaches two liquids that
					// fails slowly (seconds a state under gcc, most of the
					// sample's time under tcc). So outside the sweep UV runs at
					// each fluid's middle state alone.
					middle := t == ts[ts.len / 2] && p == ps[ps.len / 2]
					uvr := if !middle && !full {
						o['UV'].skipped++
						flash.FlashResult{}
					} else {
						flash.uv(e.fluid, u, v, e.z) or {
							assert err.msg() != '', at
							o['UV'].refused++
							why['UV: ${err.msg()}']++
							flash.FlashResult{}
						}
					}
					if uvr.phases.len > 0 {
						o['UV'].answered++
						check_answer(pm, uvr, '${at}, UV')!
						if math.abs(uvr.t / t - 1.0) > 1e-6 || math.abs(uvr.p / p - 1.0) > 1e-5
							|| uvr.phases.len != r.phases.len {
							o['UV'].moved++
						}
					}
				}
				// The vapour-fraction flashes, from a vapour–liquid split.
				if r.phases.len == 2 && r.beta > 0.0 && r.beta < 1.0 {
					tb := flash.tvf(pm, t, r.beta, e.z) or {
						assert err.msg() != '', at
						o['TVF'].refused++
						why['TVF: ${err.msg()}']++
						flash.FlashResult{}
					}
					if tb.phases.len > 0 {
						o['TVF'].answered++
						check_answer(pm, tb, '${at}, TVF')!
						if math.abs(tb.p / p - 1.0) > 1e-8 {
							o['TVF'].moved++
						}
					}
					pb := flash.pvf(pm, p, r.beta, e.z) or {
						assert err.msg() != '', at
						o['PVF'].refused++
						why['PVF: ${err.msg()}']++
						flash.FlashResult{}
					}
					if pb.phases.len > 0 {
						o['PVF'].answered++
						check_answer(pm, pb, '${at}, PVF')!
						if math.abs(pb.t / t - 1.0) > 1e-8 {
							o['PVF'].moved++
						}
					}
				}
			}
		}
		// A pure fluid's saturation by β = 0.5 at each T below Tc.
		if e.z.len == 1 {
			tc := pm.components()[0].tc
			for t in ts {
				if t >= 0.95 * tc {
					continue
				}
				r := flash.tvf(pm, t, 0.5, e.z) or {
					assert err.msg() != '', e.name
					o['saturation'].refused++
					why['saturation: ${err.msg()}']++
					continue
				}
				o['saturation'].answered++
				check_answer(pm, r, '${e.name} at ${t} K, saturated')!
			}
		}
		summary[e.name] = o.clone()
		for k, c in why {
			println('${e.name}, ${c} refused: ${k}')
		}
	}
	limits := if full { sweep_limits } else { sample_limits }
	for name, o in summary {
		println('${name}:')
		for kind, c in o {
			println('  ${kind}: ${c}')
			want := limits[name][kind] or { []int{} }
			assert want.len == 3, '${name}: no limits for ${kind}'
			assert c.answered >= want[0] && c.refused <= want[1] && c.moved <= want[2], '${name}, ${kind}: ${c}, against ${want}'
		}
		assert o.len == limits[name].len, '${name}: ${o.keys()} against ${limits[name].keys()}'
	}
	assert summary.len == limits.len
	println('phases: ${phases}; battery, worst: ∂ln φ ${worst[0]}, Cp − Cv ${worst[1]}, F’s derivatives ${worst[2]}')
}

// Below D6's floor, CPA and PC-SAFT have no state: each flash refuses,
// with its reason.
fn test_below_the_floor() {
	db := eos_db()!
	comps, ideal := records_of(db, ['n-decane'])!
	m := &PcSaft{
		...pcsaft([saft(comps[0], 4.6627, 3.8384, 243.87, 0.0, 0.0)], [], [])!
	}
	fl := thermo.new_fluid(m, ideal)!
	t := 0.9 * pcsaft_tr_floor * comps[0].tc
	if _ := flash.pt(fl.model, t, 1e5, [1.0]) {
		assert false, 'a PT flash below the floor'
	} else {
		assert err.msg() != ''
	}
	if _ := flash.tv(m, t, 1e-3, [1.0]) {
		assert false, 'a TV flash below the floor'
	} else {
		assert err.msg() != ''
	}
}

// A stability trial's extrapolation (Michelsen's dominant eigenvalue) can
// land where the model has no state: CPA's water, methanol and n-hexane at
// 25 °C from [0.1, 0.6, 0.3], whose vapour-like trial jumps to nearly pure
// hexane, which has no root there. The extrapolation is dropped and
// substitution carries on (M12 step 14): before, V 0.5.2's `next = f() or
// { none }` made an empty error of it, which the flash returned and whose
// msg() panicked (in Python, an exit with no traceback).
fn test_a_trial_extrapolated_out_of_the_model() {
	db := eos_db()!
	setup := db.cpa(['water', 'methanol', 'n-hexane'])!
	pm := setup.fluid.model
	z := [0.1, 0.6, 0.3]
	stab := flash.stability(pm, 298.15, 101325.0, z, first_proof: true)!
	assert !stab.stable
	r := flash.pt(pm, 298.15, 101325.0, z)!
	assert r.phases.map(it.label) == [thermo.PhaseLabel.liquid, .liquid2]
	check_answer(pm, r, 'CPA at [0.1, 0.6, 0.3]')!
}

// A PH or PS search's start below the model's floor (M12 step 15): the
// ideal gas's T for a liquid's H or S is far too low, so the search starts
// at half the feed's mean Tc, 164.88 K for this LKP mixture, below Lee and
// Kesler's Tr 0.3 of its pseudo-critical T (181 K), where the feed has no
// state and the flash refused. The start now moves up until it has one.
// From the PT state at 250 K and 2 MPa, PH and PS come back to it. (At
// 5 MPa the search meets three liquids, 200 to 206 K: D9's refusal.)
fn test_a_search_starting_below_the_floor() {
	db := eos_db()!
	comps, ideal := records_of(db, ['methane', 'propane', 'n-decane'])!
	m := &Lkp{
		...lkp(comps, [])!
	}
	fl := thermo.new_phase_fluid(m, ideal)!
	z := [0.5, 0.3, 0.2]
	for p in [2e6] {
		r := flash.pt(m, 250.0, p, z)!
		h, s, _, _ := totals(fl, r)
		for kind in ['PH', 'PS'] {
			b := if kind == 'PH' { flash.ph(fl, p, h, z)! } else { flash.ps(fl, p, s, z)! }
			at := '${kind} at ${p} Pa'
			check_answer(m, b, at)!
			assert math.abs(b.t / 250.0 - 1.0) <= 1e-7, '${at}: ${b.t} K'
			assert b.phases.len == r.phases.len, at
		}
	}
}

// A trial phase the model has no state for is absent, not a refusal (M12
// step 15): PC-SAFT's natural gas at 113.56 K and 1 bar, where the bubble
// line starts, has a trial phase with no volume root, and the stability
// test refused, so the line had no start. The feed's own test now counts
// it absent and judges the rest.
fn test_a_trial_with_no_state_is_absent() {
	db := eos_db()!
	names := ['methane', 'ethane', 'propane', 'n-butane', 'n-pentane']
	gas := names.map(db.find(it)!.ids.cas)
	pm := db.pcsaft(gas)!.fluid.model
	z := [0.8, 0.1, 0.05, 0.03, 0.02]
	stab := flash.stability(pm, 113.56, 1e5, z)!
	assert stab.absent >= 1, '${stab.absent}'
	assert stab.trials.len + stab.absent >= z.len + 2
	// The line's start: the bubble point at 1 bar, its incipient vapour's
	// fugacities the liquid's, checked from scratch.
	b := flash.bubble_t(pm, 1e5, z)!
	assert b.phases.len == 2 && b.beta == 0.0
	assert math.abs(b.t - 113.56) <= 0.01, '${b.t}'
	y := pm.phase(b.t, b.p, b.phases[0].state.n, .vapor)!
	x := pm.phase(b.t, b.p, b.phases[1].state.n, .liquid)!
	for i in 0 .. z.len {
		gap := math.log(y.n[i]) + y.ln_phi[i] - math.log(x.n[i]) - x.ln_phi[i]
		assert math.abs(gap) <= 1e-10, '${i}: ${gap}'
	}
}

// UV's search from a start where a TV flash answers (M12 step 15): its
// bracket's start is the one T it can't step back from. At the sample's
// middle state, CPA water–n-hexane's two liquids at 400 K and 2 MPa
// refused at exp(ln 300) K: at that V, below about 400 K, they need a
// vapour as well, three phases. It starts at 469 K, after 300, 330 and
// 375 K. (The sample holds PC-SAFT's methanol–cyclohexane, at 330 K, and
// water–1-pentanol, at 375 K, whose failed starts cost seconds each.)
fn test_uv_starts_where_a_tv_flash_answers() {
	mut done := 0
	for e in eos_fluids()! {
		if e.name != 'CPA water–n-hexane' {
			continue
		}
		ts, ps := sample(e.ts), sample(e.ps)
		t, p := ts[ts.len / 2], ps[ps.len / 2]
		pm := e.fluid.model
		r := flash.pt(pm, t, p, e.z)!
		_, _, u, v := totals(e.fluid, r)
		at := '${e.name} at ${t} K, ${p} Pa'
		b := flash.uv(e.fluid, u, v, e.z)!
		check_answer(pm, b, at)!
		assert math.abs(b.t / t - 1.0) <= 1e-7, '${at}: ${b.t} K'
		assert b.phases.len == r.phases.len, at
		done++
	}
	assert done == 1
}
