// Internal test (module mixing): the EoS/Gᴱ rules behind the flash (M12
// steps 6 and 7, criterion 6, as eos/flash_test.v does for step 5's
// models). HV, MHV1, MHV2 and PSRK on NRTL (ChemSep's bank) and UNIFAC
// (PSRK's table) go through the PT flash on a grid of states, and from
// each answer through PH, PS, TV, UV and the vapour-fraction flashes, back
// to the same state. Each answer is checked from scratch: every phase on
// its root of lower G, fugacities equal, the balances, and no composition
// below any phase's tangent plane by a scan; each phase passes the generic
// battery. Wong–Sandler joined in step 12, once the volume solvers took its
// B at T (D3 as amended, thermo.CovolumeAt). The outcomes are counted, as
// numbers that can't grow.
module mixing

import activity
import components
import flash
import json2
import math
import numeric
import os
import thermo

// MixFluid is a rule's fluid for the flashes.
struct MixFluid {
	name  string
	fluid thermo.Fluid
	helm  ?thermo.Model
	z     []f64
	ts    []f64
	ps    []f64
}

struct PsrkSub {
	id   int
	name string
	main int
	r    f64
	q    f64
}

struct PsrkMain {
	id   int
	name string
}

struct PsrkTableJson {
	subgroups    []PsrkSub
	mains        []PsrkMain
	interactions [][]f64
}

struct PsrkPure {
	name   string
	c1     f64
	c2     f64
	c3     f64
	groups [][]int
}

struct PsrkJson {
	table PsrkTableJson
	pure  []PsrkPure
}

// psrk_data is PSRK's table, as UNIFAC's with the original combinatorial
// term (D11), and Holderbaum and Gmehling's Table 1 by name.
fn psrk_data() !(activity.Table, map[string]PsrkPure) {
	d := json2.decode[PsrkJson](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm12_psrk_table.json'))!)!
	mut subs := map[int]activity.Subgroup{}
	for s in d.table.subgroups {
		subs[s.id] = activity.Subgroup{
			id:   s.id
			name: s.name
			main: s.main
			r:    s.r
			q:    s.q
		}
	}
	mut mains := map[int]string{}
	for m in d.table.mains {
		mains[m.id] = m.name
	}
	mut ia := map[int]activity.Interaction{}
	for r in d.table.interactions {
		ia[activity.interaction_key(int(r[0]), int(r[1]))] = activity.Interaction{r[2], r[3], r[4]}
	}
	mut pure := map[string]PsrkPure{}
	for p in d.pure {
		pure[p.name] = p
	}
	return activity.Table{
		variant:      .original
		subgroups:    subs
		mains:        mains
		interactions: ia
	}, pure
}

fn groups_map(g [][]int) map[int]int {
	mut m := map[int]int{}
	for p in g {
		m[p[0]] = p[1]
	}
	return m
}

// Rec is a compound's records: its component, ideal gas and CAS number.
struct Rec {
	comps []thermo.Component
	ideal []thermo.IdealGas
	cas   []string
}

fn recs(db components.Database, names []string) !Rec {
	mut out := Rec{}
	for name in names {
		r := db.find(name)!
		out = Rec{
			comps: arrays_add(out.comps, r.component()!)
			ideal: arrays_add(out.ideal, r.ideal_gas()!)
			cas:   arrays_add(out.cas, r.ids.cas)
		}
	}
	return out
}

fn arrays_add[T](a []T, x T) []T {
	mut b := a.clone()
	b << x
	return b
}

// fluid_of is a rule's fluid, its model given for TV and UV.
fn fluid_of(name string, cubic thermo.Cubic, ge activity.Model, rule Rule, r Rec, z []f64, ts []f64, ps []f64, opts GeOptions) !MixFluid {
	m := &GeCubic{
		...ge_cubic(cubic, ge, rule, opts)!
	}
	return MixFluid{name, thermo.new_fluid(m, r.ideal)!, thermo.Model(m), z, ts, ps}
}

fn mixing_fluids() ![]MixFluid {
	db := components.open(components.data_root(), [])!
	table, pure := psrk_data()!
	mut out := []MixFluid{}
	{
		r := recs(db, ['ethanol', 'water'])!
		ge := db.nrtl(r.cas)!.model
		out << fluid_of('HV PR ethanol–water NRTL', thermo.new_cubic(.pr, r.comps)!, ge, .hv,
			r, [0.4, 0.6], grid(300.0, 420.0, 7), [1e5, 5e5])!
	}
	{
		r := recs(db, ['acetone', 'water'])!
		ge := db.nrtl(r.cas)!.model
		out << fluid_of('MHV1 SRK acetone–water NRTL', thermo.new_cubic(.srk, r.comps)!, ge,
			.mhv1, r, [0.3, 0.7], grid(300.0, 420.0, 7), [1e5, 5e5])!
	}
	{
		// Wong–Sandler: acetone–water on NRTL, kᵢⱼ 0.25 (the fixture's).
		r := recs(db, ['acetone', 'water'])!
		ge := db.nrtl(r.cas)!.model
		out << fluid_of('WS PR acetone–water NRTL', thermo.new_cubic(.pr, r.comps)!, ge, .ws, r,
			[0.3, 0.7], grid(300.0, 420.0, 7), [1e5, 5e5],
			pairs: [
				WsPair{0, 1, activity.plain('0.25', 'kᵢⱼ')!},
			]
		)!
	}
	{
		names := ['acetone', 'n-hexane']
		r := recs(db, names)!
		ge := activity.new_unifac(table, names, names.map(groups_map(pure[it].groups)))!
		out << fluid_of('MHV2 SRK acetone–n-hexane UNIFAC', thermo.new_cubic(.srk, r.comps)!,
			ge, .mhv2, r, [0.5, 0.5], grid(280.0, 400.0, 7), [1e5, 5e5])!
	}
	for names in [['methanol', 'water'], ['methane', 'carbon dioxide', 'n-hexane']] {
		r := recs(db, names)!
		alphas := names.map(thermo.Alpha(thermo.MathiasCopeman{
			c1: pure[it].c1
			c2: pure[it].c2
			c3: pure[it].c3
		}))
		ge := activity.new_unifac(table, names, names.map(groups_map(pure[it].groups)))!
		cubic := thermo.new_cubic(.srk, r.comps, alphas: alphas)!
		if names.len == 2 {
			out << fluid_of('PSRK methanol–water', cubic, ge, .psrk, r, [0.5, 0.5], grid(300.0,
				420.0, 7), [1e5, 5e5])!
		} else {
			out << fluid_of('PSRK methane–CO₂–n-hexane', cubic, ge, .psrk, r, [
				0.3,
				0.2,
				0.5,
			],
				grid(250.0, 450.0, 7), [1e6, 4e6])!
		}
	}
	return out
}

fn grid(a f64, b f64, n int) []f64 {
	return []f64{len: n, init: a + (b - a) * f64(index) / f64(n - 1)}
}

// sample is a grid's ends and middle: the states test_every_flash runs by
// default, a few minutes under tcc. REFLUX_EOS_SWEEP=1 runs every state of
// every grid, the sweep.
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
// the sample's, and the sweep's (REFLUX_EOS_SWEEP=1). Since M12 step 15
// there are none refused. Before it, every refusal was UV's, in the TV
// flash its search runs at each T:
// - at its fallback start, exp(ln 300 K), where a liquid's V lies just
//   inside the two-phase region, a trace of vapour: CI's run 48397552773
//   refused some and not others by the compiler's rounding. Brent stopped
//   a few ulps of ln P wide, 2.6e-11 of V an ulp, and the TV flash now
//   tries the doubles between (Wong–Sandler's then meets 1e-10); where
//   V(P) is noise across them (MHV2's, 2e-9, the trace's β ill-conditioned
//   whatever the PT flash's tol) no PT flash meets 1e-10, so the TV flash
//   refuses, and UV's search starts at a T beside 300 K instead;
// - the search stepping to 200 K, where acetone–n-hexane's state is two
//   liquids and a vapour (8% off V), or past methanol–water's range: UV's
//   search now steps back from a T where the TV flash fails.
const sample_limits = {
	'HV PR ethanol–water NRTL':         {
		'PT':  [6, 0, 0]
		'PH':  [6, 0, 0]
		'PS':  [6, 0, 0]
		'TV':  [6, 0, 0]
		'UV':  [1, 0, 0]
		'TVF': [1, 0, 0]
		'PVF': [1, 0, 0]
	}
	'MHV1 SRK acetone–water NRTL':      {
		'PT':  [6, 0, 0]
		'PH':  [6, 0, 0]
		'PS':  [6, 0, 0]
		'TV':  [6, 0, 0]
		'UV':  [1, 0, 0]
		'TVF': [1, 0, 0]
		'PVF': [1, 0, 0]
	}
	'WS PR acetone–water NRTL':         {
		'PT':  [6, 0, 0]
		'PH':  [6, 0, 0]
		'PS':  [6, 0, 0]
		'TV':  [6, 0, 0]
		'UV':  [1, 0, 0]
		'TVF': [1, 0, 0]
		'PVF': [1, 0, 0]
	}
	'MHV2 SRK acetone–n-hexane UNIFAC': {
		'PT': [6, 0, 0]
		'PH': [6, 0, 0]
		'PS': [6, 0, 0]
		'TV': [6, 0, 0]
		'UV': [1, 0, 0]
	}
	'PSRK methanol–water':              {
		'PT': [6, 0, 0]
		'PH': [6, 0, 0]
		'PS': [6, 0, 0]
		'TV': [6, 0, 0]
		'UV': [1, 0, 0]
	}
	'PSRK methane–CO₂–n-hexane':        {
		'PT':  [6, 0, 0]
		'PH':  [6, 0, 0]
		'PS':  [6, 0, 0]
		'TV':  [6, 0, 0]
		'UV':  [1, 0, 0]
		'TVF': [5, 0, 0]
		'PVF': [5, 0, 0]
	}
}

const sweep_limits = {
	'HV PR ethanol–water NRTL':         {
		'PT':  [14, 0, 0]
		'PH':  [14, 0, 0]
		'PS':  [14, 0, 0]
		'TV':  [14, 0, 0]
		'UV':  [14, 0, 0]
		'TVF': [1, 0, 0]
		'PVF': [1, 0, 0]
	}
	'MHV1 SRK acetone–water NRTL':      {
		'PT':  [14, 0, 0]
		'PH':  [14, 0, 0]
		'PS':  [14, 0, 0]
		'TV':  [14, 0, 0]
		'UV':  [14, 0, 0]
		'TVF': [3, 0, 0]
		'PVF': [3, 0, 0]
	}
	'WS PR acetone–water NRTL':         {
		'PT':  [14, 0, 0]
		'PH':  [14, 0, 0]
		'PS':  [14, 0, 0]
		'TV':  [14, 0, 0]
		'UV':  [14, 0, 0]
		'TVF': [3, 0, 0]
		'PVF': [3, 0, 0]
	}
	'MHV2 SRK acetone–n-hexane UNIFAC': {
		'PT':  [14, 0, 0]
		'PH':  [14, 0, 0]
		'PS':  [14, 0, 0]
		'TV':  [14, 0, 0]
		'UV':  [14, 0, 0]
		'TVF': [1, 0, 0]
		'PVF': [1, 0, 0]
	}
	'PSRK methanol–water':              {
		'PT':  [14, 0, 0]
		'PH':  [14, 0, 0]
		'PS':  [14, 0, 0]
		'TV':  [14, 0, 0]
		'UV':  [14, 0, 0]
		'TVF': [1, 0, 0]
		'PVF': [1, 0, 0]
	}
	'PSRK methane–CO₂–n-hexane':        {
		'PT':  [14, 0, 0]
		'PH':  [14, 0, 0]
		'PS':  [14, 0, 0]
		'TV':  [14, 0, 0]
		'UV':  [14, 0, 0]
		'TVF': [12, 0, 0]
		'PVF': [12, 0, 0]
	}
}

fn test_every_flash() {
	full := os.getenv('REFLUX_EOS_SWEEP') != ''
	mut summary := map[string]map[string]Outcomes{}
	mut worst := []f64{len: 4}
	mut phases := map[string]int{}
	for e in mixing_fluids()! {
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
		}
	}
	println('phases: ${phases}; battery, worst: ∂ln φ ${worst[0]}, Cp − Cv ${worst[1]}, F’s derivatives ${worst[2]}')
	for name, o in summary {
		for kind, c in o {
			want := limits[name][kind] or { []int{} }
			assert want.len == 3, '${name}: no limits for ${kind}'
			assert c.answered >= want[0] && c.refused <= want[1] && c.moved <= want[2], '${name}, ${kind}: ${c}, against ${want}'
		}
		assert o.len == limits[name].len, '${name}: ${o.keys()} against ${limits[name].keys()}'
	}
	assert summary.len == limits.len
}

// A TV flash where V(P) is steep (M12 step 15): Wong–Sandler's sample
// state's V (360 K, 5 bar) at exp(ln 300) K, one ulp below 300 K, is a
// liquid with a trace of vapour, 2.6e-11 of V an ulp of ln P. Brent stopped
// a few ulps wide, its ends −1.3e-10 and +5.8e-10 off against vtol 1e-10,
// and refused; the doubles between are each flashed for one that meets it.
// Whether one does is the compiler's rounding: under tcc here one does; on
// CI's Windows gcc (and gcc here) none of the five or so between does, the
// nearest 2.9e-10 off, and the flash refuses, as it must, for no
// convergence.
fn test_a_tv_flash_where_v_of_p_is_steep() ! {
	for e in mixing_fluids()! {
		if e.name != 'WS PR acetone–water NRTL' {
			continue
		}
		m := e.helm or { return error('no model') }
		r := flash.pt(e.fluid.model, 360.0, 5e5, e.z)!
		_, _, _, v := totals(e.fluid, r)
		t := math.exp(math.log(300.0))
		q := flash.tv(m, t, v, e.z) or {
			assert err is flash.FlashError, err.msg()
			if err is flash.FlashError {
				assert err.kind == .no_convergence && err.reason.contains('with V off by'), err.msg()
			}
			return
		}
		mut got := 0.0
		for ph in q.phases {
			got += ph.fraction * ph.state.molar_volume()
		}
		assert q.phases.len == 2 && q.beta < 1e-3, '${q.phases.len} phases, β ${q.beta}'
		assert math.abs(got / v - 1.0) <= 1e-10, '${got / v - 1.0}'
		return
	}
	assert false, 'no WS fluid'
}
