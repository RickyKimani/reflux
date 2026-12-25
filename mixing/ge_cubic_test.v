// Internal test (module mixing): the EoS/Gᴱ rules against mpmath's
// implementations of their papers, each rule's limit (criterion 5), the
// pure-component limit, PSRK's table against the papers and PSRK against
// thermo's, and the refusals.
module mixing

import activity
import json2
import math
import numeric
import os
import thermo

struct MixComp {
	name   string
	tc     f64
	pc     f64
	omega  f64
	mw     f64
	groups [][]int
	mc     []f64
}

struct NrtlSpec {
	i      int
	j      int
	tau_ij []f64
	tau_ji []f64
	alpha  []f64
}

struct GeSpec {
	kind  string
	pairs []NrtlSpec
}

struct WsSpec {
	i int
	j int
	k []f64
}

struct MixState {
	t    f64 @[json: 'T']
	v    f64 @[json: 'V']
	n    []f64
	f    f64
	f_t  f64
	f_v  f64
	f_n  []f64
	f_tt f64
	f_tv f64
	f_vv f64
	f_tn []f64
	f_vn []f64
	f_nn []f64
}

struct MixCase {
	name   string
	kind   string
	rule   string
	comps  []MixComp
	ge     GeSpec
	ws     []WsSpec
	states []MixState
}

struct MixFixture {
	cases []MixCase
}

struct TableSub {
	id   int
	name string
	main int
	r    f64
	q    f64
}

struct TableMain {
	id   int
	name string
}

struct PsrkTable {
	subgroups    []TableSub
	mains        []TableMain
	interactions [][]f64
}

struct HgPair {
	i    int
	j    int
	a_ij f64
	a_ji f64
	b_ij f64
	b_ji f64
	c_ij f64
	c_ji f64
}

struct HgGas {
	name string
	id   int
	r    f64
	q    f64
}

struct Holderbaum {
	table3 []HgGas
	table4 []HgPair
}

struct HoSub {
	main int
	id   int
	name string
	r    f64
	q    f64
}

struct HoPair {
	i  int
	j  int
	ij []?f64
	ji []?f64
}

struct Horstmann {
	table1 []HoSub
	table2 []HoPair
}

struct Kept {
	i     int
	j     int
	paper []f64
	table []f64
}

struct PsrkComp {
	name   string
	tc     f64
	pc     f64
	c1     f64
	c2     f64
	c3     f64
	groups [][]int
}

struct PsrkState {
	comps          []PsrkComp
	x              []f64
	t              f64 @[json: 'T']
	p              f64 @[json: 'P']
	a_alpha        f64
	da_alpha_dt    f64 @[json: 'da_alpha_dT']
	d2a_alpha_dt2  f64 @[json: 'd2a_alpha_dT2']
	b              f64
	volumes        []f64
	ln_gamma       []f64
	dln_gamma_dt   []f64 @[json: 'dln_gamma_dT']
	d2ln_gamma_dt2 []f64 @[json: 'd2ln_gamma_dT2']
}

struct PsrkFixture {
	table          PsrkTable
	kept           []Kept
	holderbaum1991 Holderbaum
	horstmann2005  Horstmann
	states         []PsrkState
}

fn psrk_fixture() !PsrkFixture {
	return json2.decode[PsrkFixture](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm12_psrk_table.json'))!)!
}

// psrk_table is the fixture's table as UNIFAC's, with the original's
// combinatorial term (D11).
fn psrk_table(t PsrkTable) activity.Table {
	mut subs := map[int]activity.Subgroup{}
	for s in t.subgroups {
		subs[s.id] = activity.Subgroup{
			id:   s.id
			name: s.name
			main: s.main
			r:    s.r
			q:    s.q
		}
	}
	mut mains := map[int]string{}
	for m in t.mains {
		mains[m.id] = m.name
	}
	mut ia := map[int]activity.Interaction{}
	for r in t.interactions {
		ia[activity.interaction_key(int(r[0]), int(r[1]))] = activity.Interaction{r[2], r[3], r[4]}
	}
	return activity.Table{
		variant:      .original
		subgroups:    subs
		mains:        mains
		interactions: ia
	}
}

fn worst_rel(a []f64, b []f64) f64 {
	mut scale := 0.0
	for x in b {
		scale = math.max(scale, math.abs(x))
	}
	mut w := 0.0
	for i in 0 .. a.len {
		w = math.max(w, math.abs(a[i] - b[i]) / scale)
	}
	return w
}

fn kind_of(s string) thermo.CubicKind {
	return if s == 'pr' { thermo.CubicKind.pr } else { thermo.CubicKind.srk }
}

fn rule_of(s string) Rule {
	return match s {
		'hv' { Rule.hv }
		'mhv1' { Rule.mhv1 }
		'mhv2' { Rule.mhv2 }
		'ws' { Rule.ws }
		else { Rule.psrk }
	}
}

fn groups_of(g [][]int) map[int]int {
	mut m := map[int]int{}
	for p in g {
		m[p[0]] = p[1]
	}
	return m
}

// model_of is a fixture case's model: its cubic (Soave's α, or Mathias and
// Copeman's), and NRTL with τ = a + b/T and α = a + s(T/300 K − 1), or
// UNIFAC on PSRK's table.
fn model_of(c MixCase, table activity.Table) !GeCubic {
	kind := kind_of(c.kind)
	comps := c.comps.map(thermo.Component{
		name:  it.name
		tc:    it.tc
		pc:    it.pc
		omega: it.omega
		mw:    it.mw
	})
	alphas := c.comps.map(if it.mc.len == 3 {
		thermo.Alpha(thermo.MathiasCopeman{
			c1: it.mc[0]
			c2: it.mc[1]
			c3: it.mc[2]
		})
	} else {
		kind.default_alpha(it.omega)
	})
	cubic := thermo.new_cubic(kind, comps, alphas: alphas)!
	names := c.comps.map(it.name)
	ge := if c.ge.kind == 'nrtl' {
		mut pairs := []activity.NrtlPair{}
		for p in c.ge.pairs {
			pairs << activity.NrtlPair{p.i, p.j, activity.plain('${p.tau_ij[0]} + (${p.tau_ij[1]} K)/T',
				'τ')!, activity.plain('${p.tau_ji[0]} + (${p.tau_ji[1]} K)/T', 'τ')!, activity.plain('${p.alpha[0]} + ${p.alpha[1]}*(T/(300 K) - 1)',
				'α')!}
		}
		activity.Model(activity.new_nrtl(names, pairs)!)
	} else {
		activity.Model(activity.new_unifac(table, names, c.comps.map(groups_of(it.groups)))!)
	}
	mut ws := []WsPair{}
	for p in c.ws {
		ws << WsPair{p.i, p.j, activity.plain('${p.k[0]} + ${p.k[1]}*(T/(300 K) - 1)', 'kᵢⱼ')!}
	}
	return ge_cubic(cubic, ge, rule_of(c.rule), pairs: ws)!
}

fn mix_fixture() !MixFixture {
	return json2.decode[MixFixture](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm12_mixing.json'))!)!
}

// F and every derivative against mpmath's implementation of each paper
// (tools/gen_m12_mixing.py), within 1e-12 of its family's size (criterion
// 5): ln γ's derivatives are the jets' exact ones, and α's and B's are
// chains of them. residual's first derivatives are residual2's.
fn test_against_mpmath() {
	f := mix_fixture()!
	table := psrk_table(psrk_fixture()!.table)
	mut worst := map[string]f64{}
	for c in f.cases {
		m := model_of(c, table)!
		for s in c.states {
			r := m.residual2(s.t, s.v, s.n)
			for pair in [[[r.f], [s.f]], [[r.f_t], [s.f_t]], [[r.f_v], [s.f_v]], [r.f_n, s.f_n],
				[[r.f_tt], [s.f_tt]], [[r.f_tv], [s.f_tv]], [[r.f_vv], [s.f_vv]], [r.f_tn, s.f_tn],
				[r.f_vn, s.f_vn], [r.f_nn, s.f_nn]] {
				w := worst_rel(pair[0], pair[1])
				assert w <= 1e-12, '${c.name} at ${s.t} K, ${s.v} m³: ${pair[0]} against ${pair[1]}'
				worst[c.rule] = math.max(worst[c.rule], w)
			}
			r1 := m.residual(s.t, s.v, s.n)
			assert worst_rel([r1.f, r1.f_v, r1.f_vv, r1.f_t], [r.f, r.f_v, r.f_vv, r.f_t]) <= 1e-15
			assert worst_rel(r1.f_n, r.f_n) <= 1e-15
			vf := m.volume_function(s.t, s.n).at(s.v)
			assert worst_rel([vf.f, vf.f_v, vf.f_vv], [r.f, r.f_v, r.f_vv]) <= 1e-15
		}
	}
	println('mixing rules against mpmath: ${worst}')
}

// A pure component: every rule's α is its own αᵢ and its b its bᵢ, so F at
// n = eᵢ is the cubic's to rounding (the absent component's ∂F/∂n aside,
// which is the rule's cross term).
fn test_pure_limit() {
	f := mix_fixture()!
	table := psrk_table(psrk_fixture()!.table)
	mut worst := 0.0
	for c in f.cases {
		m := model_of(c, table)!
		cubic := thermo.new_cubic(m.kind, m.comps, alphas: m.alphas)!
		s := c.states[0]
		for i in 0 .. m.comps.len {
			mut n := []f64{len: m.comps.len}
			n[i] = 0.7
			for v in [1.6 * 0.7 * m.b[i], 300.0 * 0.7 * m.b[i]] {
				a := m.residual2(s.t, v, n)
				b := cubic.residual2(s.t, v, n)
				w := worst_rel([a.f, a.f_v, a.f_vv, a.f_t, a.f_tt, a.f_tv, a.f_n[i], a.f_vn[i],
					a.f_tn[i], a.f_nn[i * n.len + i]], [b.f, b.f_v, b.f_vv, b.f_t, b.f_tt, b.f_tv,
					b.f_n[i], b.f_vn[i], b.f_tn[i], b.f_nn[i * n.len + i]])
				assert w <= 1e-13, '${c.name}, ${m.comps[i].name} alone at ${v} m³: ${w}'
				worst = math.max(worst, w)
			}
		}
	}
	// van der Waals, whose f is its limit 1/(V + δB), on the first case's
	// compounds and Gᴱ.
	c := f.cases[0]
	base := model_of(c, table)!
	vdw := thermo.new_cubic(.vdw, base.comps)!
	for rule in [Rule.hv, .mhv1] {
		m := ge_cubic(vdw, base.ge, rule)!
		for i in 0 .. 2 {
			mut n := []f64{len: 2}
			n[i] = 0.7
			for v in [1.6 * 0.7 * m.b[i], 300.0 * 0.7 * m.b[i]] {
				a := m.residual2(340.0, v, n)
				b := vdw.residual2(340.0, v, n)
				w := worst_rel([a.f, a.f_v, a.f_vv, a.f_t, a.f_tt, a.f_tv, a.f_n[i], a.f_vn[i],
					a.f_tn[i], a.f_nn[i * 3]], [b.f, b.f_v, b.f_vv, b.f_t, b.f_tt, b.f_tv, b.f_n[i],
					b.f_vn[i], b.f_tn[i], b.f_nn[i * 3]])
				assert w <= 1e-13, 'van der Waals ${rule}, ${m.comps[i].name} alone at ${v} m³: ${w}'
				worst = math.max(worst, w)
			}
		}
	}
	println('pure limit: ${worst}')
}

// g_eos is the equation of state's Gᴱ/RT at (T, P, x): Σ xᵢ(ln φᵢ − ln φᵢ⁰),
// each on its liquid root, φᵢ⁰ the rule's own at xᵢ = 1.
fn g_eos(m &GeCubic, t f64, p f64, x []f64) !f64 {
	mix := thermo.solve_tp(m, t, p, x, .liquid)!
	mut g := 0.0
	for i in 0 .. x.len {
		if x[i] == 0.0 {
			continue
		}
		mut e := []f64{len: x.len}
		e[i] = 1.0
		pure := thermo.solve_tp(m, t, p, e, .liquid)!
		g += x[i] * (mix.ln_phi[i] - pure.ln_phi[i])
	}
	return g
}

fn g_model(m &GeCubic, t f64, x []f64) !f64 {
	mut w := m.ge.work()
	activity.eval(m.ge, t, x, activity.ln_gamma_only, mut w)!
	mut g := 0.0
	for i in 0 .. x.len {
		g += x[i] * w.ln_gamma[i]
	}
	return g
}

// g_res is Gʳ/RT at (T, P, x), Σx = 1, on the liquid root: F + PV/RT − 1 −
// ln(PV/RT), stationary in V at the root, so a root's error moves it only
// to second order (ln φ, from F_n, moves to first: near B at 1e13 Pa a
// root's 1e-12 is 1e-6 in V − B).
fn g_res(m &GeCubic, t f64, p f64, x []f64) !f64 {
	st := thermo.solve_tp(m, t, p, x, .liquid)!
	pv := p * st.v / (thermo.r_gas * t)
	return m.residual(t, st.v, x).f + pv - 1.0 - math.log(pv)
}

// g_eos_gibbs is the equation of state's Gᴱ/RT by Gʳ: Gʳ(x) − Σ xᵢ Gʳᵢ.
fn g_eos_gibbs(m &GeCubic, t f64, p f64, x []f64) !f64 {
	mut g := g_res(m, t, p, x)!
	for i in 0 .. x.len {
		if x[i] == 0.0 {
			continue
		}
		mut e := []f64{len: x.len}
		e[i] = 1.0
		g -= x[i] * g_res(m, t, p, e)!
	}
	return g
}

// Huron and Vidal's limit: at infinite pressure the equation of state's Gᴱ
// is the model's (criterion 5). The gap Δ(P) is a series in 1/P, so two
// Richardson steps over P, 2P and 4P leave its 1/P³ term: R₁(P) = 2Δ(2P) −
// Δ(P), then (4R₁(2P) − R₁(P))/3. At 1e12 Pa the 1/P² term is 1% of Δ, so
// the 1/P³ left is about 1e-11 of gᴱ, and PV/RT about 2e4, so Gʳ's
// rounding about 4e-12. Measured: 4Δ(4P)/Δ(P) − 1 at most 1.2e-3; the
// extrapolated gap 3.8e-10 of gᴱ at worst.
fn test_huron_vidal_limit() {
	f := mix_fixture()!
	table := psrk_table(psrk_fixture()!.table)
	mut worst := 0.0
	mut steady := 0.0
	for c in f.cases {
		if c.rule != 'hv' {
			continue
		}
		m := model_of(c, table)!
		for t in [300.0, 350.0, 400.0] {
			for x0 in [0.2, 0.5, 0.8] {
				x := [x0, 1.0 - x0]
				ge := g_model(&m, t, x)!
				mut d := []f64{}
				for p in [1e12, 2e12, 4e12] {
					d << g_eos_gibbs(&m, t, p, x)! - ge
				}
				// Δ falls as 1/P.
				st := math.abs(4.0 * d[2] / d[0] - 1.0)
				steady = math.max(steady, st)
				assert st <= 2e-3, '${c.name} at ${t} K: ${d}'
				r0 := 2.0 * d[1] - d[0]
				r1 := 2.0 * d[2] - d[1]
				lim := (4.0 * r1 - r0) / 3.0
				w := math.abs(lim) / math.abs(ge)
				assert w <= 1e-9, '${c.name} at ${t} K, x ${x}: ${lim} against gᴱ ${ge}'
				worst = math.max(worst, w)
			}
		}
	}
	println('Huron–Vidal at infinite pressure: ${worst} of gᴱ; 4Δ(4P)/Δ(P) − 1 ${steady}')
}

// q_zero is Michelsen's q(α) (his eq. 4 with 5) for the cubic: ln(f₀/RT) +
// ln b of a fluid at zero pressure, −1 − ln(u − 1) − α·ln((u + δ₁)/(u +
// δ₂))/(δ₁ − δ₂), u = v/b the smaller root of P = 0, (u + δ₁)(u + δ₂) =
// α(u − 1).
fn q_zero(m &GeCubic, al f64) f64 {
	s := m.delta1 + m.delta2
	p := m.delta1 * m.delta2
	u := 0.5 * (al - s - math.sqrt((al - s) * (al - s) - 4.0 * (p + al)))
	return -1.0 - math.log(u - 1.0) - al * math.log((u + m.delta1) / (u + m.delta2)) / (m.delta1 - m.delta2)
}

// MHV1's and MHV2's zero-pressure approximation (criterion 5). The papers'
// identity (Michelsen 1990, eq. 9): at zero pressure the equation of
// state's gᴱ + Σ xᵢ ln(b/bᵢ) is q(α) − Σ xᵢ q(αᵢ) exactly, which holds
// through the model's fugacities at 1e-6 Pa to 1e-9 (measured 2.3e-12: P·v/RT
// there is 2e-14). The rules replace q by h(α) = q₀ + q₁α (+ q₂α²), fitted
// over 10 < α < 13, so gᴱ_EOS − gᴱ = [q − h](α) − Σ xᵢ[q − h](αᵢ), the
// papers' stated error, which they give as a figure, not a number: here
// it's recorded as numbers that can't grow, and MHV2's worst held below
// MHV1's, Dahl and Michelsen's better match (not at every state: at 373 K,
// x 0.9 MHV1's errors cancel to 5.5e-4 against MHV2's 1.9e-3). Measured:
// the identity 9.9e-15; the gap at worst MHV1 0.0542, MHV2 0.0224 (of RT,
// acetone–water at 300–373 K, α 9 to 17).
fn test_zero_pressure_approximation() {
	f := mix_fixture()!
	table := psrk_table(psrk_fixture()!.table)
	mut worst := map[string]f64{}
	mut ident := 0.0
	mut gaps := map[string][]f64{}
	for c in f.cases {
		if c.name !in ['MHV1 SRK acetone–water NRTL', 'MHV2 SRK acetone–water NRTL'] {
			continue
		}
		m := model_of(c, table)!
		for t in [300.0, 340.0, 373.0] {
			for x0 in [0.1, 0.3, 0.5, 0.7, 0.9] {
				x := [x0, 1.0 - x0]
				ge := g_model(&m, t, x)!
				geos := g_eos(&m, t, 1e-6, x)!
				mx := m.mix(t, x, 0)!
				p := m.pure(t)
				bb := mx.b
				al := mx.q / bb
				mut lnb := 0.0
				mut rhs := q_zero(&m, al)
				for i in 0 .. 2 {
					lnb += x[i] * math.log(bb / m.b[i])
					rhs -= x[i] * q_zero(&m, p.al[i])
				}
				d := math.abs(geos + lnb - rhs)
				assert d <= 1e-9, '${c.name} at ${t} K, x ${x}: ${geos + lnb} against q’s ${rhs}'
				ident = math.max(ident, d)
				gaps[c.rule] << math.abs(geos - ge)
				worst[c.rule] = math.max(worst[c.rule], math.abs(geos - ge))
			}
		}
	}
	println('zero pressure: the identity ${ident}; gᴱ_EOS − gᴱ, worst ${worst}')
	assert worst['mhv2'] < worst['mhv1']
	assert worst['mhv1'] <= 0.0542
	assert worst['mhv2'] <= 0.0225
}

// Wong and Sandler's condition: the mixture's second virial coefficient,
// b − a/RT, is quadratic in x, ΣΣ xᵢxⱼ(b − a/RT)ᵢⱼ with their combining
// rule (criterion 5). B₂ from F: −V²F_V/n² → B₂ as V → ∞, its error O(1/V),
// so 2g(2V) − g(V) at V = 100 m³ (for a mole) leaves O(1/V²). Held within
// 1e-12 of the pure terms' size: C/V² is about b²/V², 2.5e-13 of b. Measured:
// 3.3e-13.
fn test_wong_sandler_virial() {
	f := mix_fixture()!
	table := psrk_table(psrk_fixture()!.table)
	mut worst := 0.0
	for c in f.cases {
		if c.rule != 'ws' {
			continue
		}
		m := model_of(c, table)!
		nc := m.comps.len
		for t in [300.0, 350.0, 450.0] {
			for s in c.states {
				x := s.n.map(it / numeric.sum(s.n))
				g1 := -1e4 * m.residual(t, 100.0, x).f_v
				g2 := -4e4 * m.residual(t, 200.0, x).f_v
				b2 := 2.0 * g2 - g1
				// From scratch: aᵢ = a_c,i·α(Tr), kᵢⱼ by the fixture's numbers.
				rt := thermo.r_gas * t
				mut ci := []f64{len: nc}
				for i in 0 .. nc {
					al, _, _ := m.alphas[i].eval(t / m.comps[i].tc)
					ci[i] = m.b[i] - m.ac[i] * al / rt
				}
				mut k := []f64{len: nc * nc}
				for p in c.ws {
					k[p.i * nc + p.j] = p.k[0] + p.k[1] * (t / 300.0 - 1.0)
					k[p.j * nc + p.i] = k[p.i * nc + p.j]
				}
				mut want := 0.0
				mut scale := 0.0
				for i in 0 .. nc {
					scale = math.max(scale, math.abs(ci[i]))
					for j in 0 .. nc {
						want += x[i] * x[j] * 0.5 * (ci[i] + ci[j]) * (1.0 - k[i * nc + j])
					}
				}
				w := math.abs(b2 - want) / scale
				assert w <= 1e-12, '${c.name} at ${t} K, x ${x}: ${b2} against ${want}'
				worst = math.max(worst, w)
			}
		}
	}
	println('Wong–Sandler B₂: ${worst}')
}

struct Try {
	what string
	make fn () !GeCubic @[required]
}

// What a rule refuses when it's made, and a state with no α.
fn test_refusals() {
	comps := [thermo.Component{
		name:  'a'
		tc:    400.0
		pc:    4e6
		omega: 0.2
		mw:    0.05
	}, thermo.Component{
		name:  'b'
		tc:    500.0
		pc:    3e6
		omega: 0.3
		mw:    0.07
	}]
	srk := thermo.new_cubic(.srk, comps)!
	pr := thermo.new_cubic(.pr, comps)!
	one := activity.plain('1', 'τ')!
	nrtl := activity.new_nrtl(['a', 'b'], [
		activity.NrtlPair{0, 1, one, one, activity.plain('0.3', 'α')!},
	])!
	al := activity.plain('0.3', 'α')!
	three := activity.new_nrtl(['a', 'b', 'c'], [
		activity.NrtlPair{0, 1, one, one, al},
		activity.NrtlPair{0, 2, one, one, al},
		activity.NrtlPair{1, 2, one, one, al},
	])!
	k := activity.plain('0.1', 'k')!
	kij := thermo.new_cubic(.srk, comps, kij: [0.0, 0.1, 0.1, 0.0])!
	tries := [
		Try{'a three-component Gᴱ', fn [srk, pr, nrtl, three, k, kij] () !GeCubic {
			return ge_cubic(srk, three, .mhv1)
		}},
		Try{'a cubic kᵢⱼ', fn [srk, pr, nrtl, three, k, kij] () !GeCubic {
			return ge_cubic(kij, nrtl, .hv)
		}},
		Try{'PSRK on PR', fn [srk, pr, nrtl, three, k, kij] () !GeCubic {
			return ge_cubic(pr, nrtl, .psrk)
		}},
		Try{'MHV2 on PR', fn [srk, pr, nrtl, three, k, kij] () !GeCubic {
			return ge_cubic(pr, nrtl, .mhv2)
		}},
		Try{'MHV2 on PR, q₁ alone', fn [srk, pr, nrtl, three, k, kij] () !GeCubic {
			return ge_cubic(pr, nrtl, .mhv2, q1: -0.43)
		}},
		Try{'kᵢⱼ on HV', fn [srk, pr, nrtl, three, k, kij] () !GeCubic {
			return ge_cubic(srk, nrtl, .hv, pairs: [WsPair{0, 1, k}])
		}},
		Try{'q₁ on HV', fn [srk, pr, nrtl, three, k, kij] () !GeCubic {
			return ge_cubic(srk, nrtl, .hv, q1: -0.6)
		}},
		Try{'q₂ on MHV1', fn [srk, pr, nrtl, three, k, kij] () !GeCubic {
			return ge_cubic(srk, nrtl, .mhv1, q2: -0.01)
		}},
		Try{'a positive q₁', fn [srk, pr, nrtl, three, k, kij] () !GeCubic {
			return ge_cubic(srk, nrtl, .mhv1, q1: 0.5)
		}},
		Try{'a positive q₂', fn [srk, pr, nrtl, three, k, kij] () !GeCubic {
			return ge_cubic(srk, nrtl, .mhv2, q2: 0.01)
		}},
		Try{'a NaN q₁', fn [srk, pr, nrtl, three, k, kij] () !GeCubic {
			return ge_cubic(srk, nrtl, .mhv1, q1: math.nan())
		}},
		Try{'an infinite q₁', fn [srk, pr, nrtl, three, k, kij] () !GeCubic {
			return ge_cubic(srk, nrtl, .mhv1, q1: math.inf(-1))
		}},
		Try{'an infinite q₂', fn [srk, pr, nrtl, three, k, kij] () !GeCubic {
			return ge_cubic(srk, nrtl, .mhv2, q2: math.inf(-1))
		}},
		Try{'kᵢᵢ', fn [srk, pr, nrtl, three, k, kij] () !GeCubic {
			return ge_cubic(pr, nrtl, .ws, pairs: [WsPair{1, 1, k}])
		}},
		Try{'k of a third', fn [srk, pr, nrtl, three, k, kij] () !GeCubic {
			return ge_cubic(pr, nrtl, .ws, pairs: [WsPair{0, 2, k}])
		}},
		Try{'two kᵢⱼ', fn [srk, pr, nrtl, three, k, kij] () !GeCubic {
			return ge_cubic(pr, nrtl, .ws, pairs: [WsPair{0, 1, k}, WsPair{1, 0, k}])
		}},
	]
	for tr in tries {
		if m := tr.make() {
			assert false, '${tr.what}: made ${m.rule}'
		} else {
			assert err is MixingError, tr.what
			println('${tr.what}: ${err.msg()}')
		}
	}
	// MHV2 on PR with both q's is made.
	ge_cubic(pr, nrtl, .mhv2, q1: -0.4347, q2: -0.003654)!
	// h(α) with no root: φ beyond q₁²/(−4q₂), NaN through F and refused by
	// the solvers. At 2000 K the αᵢ are nearly 0, so φ is about gᴱ, 0.9 at
	// τ = 5, past 0.57 for q₂ = −0.1: the square root's argument is −0.13,
	// between −1 and 0, so the refusal is h's own and not a NaN's later.
	five := activity.plain('5', 'τ')!
	strong := activity.new_nrtl(['a', 'b'], [
		activity.NrtlPair{0, 1, five, five, activity.plain('0.3', 'α')!},
	])!
	m := ge_cubic(srk, strong, .mhv2, q1: -0.478, q2: -0.1)!
	if mx := m.mix(2000.0, [0.5, 0.5], 2) {
		assert false, 'α ${mx.q / mx.b} with no root'
	} else {
		assert err.msg().contains('no root'), err.msg()
	}
	assert math.is_nan(m.residual2(2000.0, 1e-3, [0.5, 0.5]).f_nn[1])
	assert math.is_nan(m.volume_function(2000.0, [0.5, 0.5]).at(1e-3).f_v)
	if st := thermo.solve_tp(&m, 2000.0, 1e5, [0.5, 0.5], .stable) {
		assert false, 'a state with no α: ${st.v}'
	}
	h := ge_cubic(srk, nrtl, .hv)!
	assert math.is_nan(h.residual(-1.0, 1e-3, [0.5, 0.5]).f)
	assert math.is_nan(h.residual(300.0, 1e-3, [0.5, math.nan()]).f_t), 'a NaN amount'
}

// Wong–Sandler's B depends on T, and the volume solvers take it through
// thermo.CovolumeAt (D3, as amended in step 12): each root lies above B at
// its T, not above Σnᵢbᵢ, and is a root, P(T, V) = P to 1e-10. Its B at
// (T, n) is the one F was held to mpmath with (B's own test, above).
fn test_wong_sandler_volume_roots() {
	f := mix_fixture()!
	table := psrk_table(psrk_fixture()!.table)
	mut seen := 0
	mut told := 0
	for c in f.cases {
		if c.rule != 'ws' {
			continue
		}
		seen++
		m := model_of(c, table)!
		n := c.states[0].n
		for p in [1e5, 1e6, 1e7] {
			for t in [300.0, 350.0, 450.0] {
				st := thermo.solve_tp(&m, t, p, n, .stable)!
				b := m.min_volume_at(t, n)
				mx := m.mix(t, n, 0)!
				assert b == mx.b && b != m.min_volume(n), '${c.name}: B at ${t} K'
				assert st.v > b, '${c.name} at ${t} K, ${p} Pa: V ${st.v} below B ${b}'
				pv := thermo.pressure(&m, t, st.v, n)
				assert math.abs(pv / p - 1.0) <= 1e-10, '${c.name} at ${t} K, ${p} Pa: ${pv}'
			}
		}
		// A label's four covolumes are B(T)'s: at a V between four of B(T)
		// and four of Σnᵢbᵢ, the rule says vapour where V is past B(T)'s,
		// else Π decides, where it says liquid.
		for t in [300.0, 350.0, 450.0] {
			b, b0 := m.min_volume_at(t, n), m.min_volume(n)
			v := 2.0 * (b + b0)
			pi := thermo.pip(&m, t, v, n)
			if (v < 4.0 * b && pi > 1.0) || v > 4.0 * b {
				label := thermo.phase_label(&m, thermo.State{ t: t, v: v, n: n })
				want := if v > 4.0 * b { thermo.PhaseLabel.vapor } else { thermo.PhaseLabel.liquid }
				assert label == want, '${c.name} at ${t} K: ${label}'
				told++
			}
		}
		// Where B has none (T ≤ 0), no state: the solvers refuse.
		if st := thermo.solve_tp(&m, -1.0, 1e5, n, .stable) {
			assert false, '${c.name}: a root at ${st.v}'
		}
	}
	assert seen == 2 && told == 6, '${told} labels told apart'
}

// PSRK's table against the papers (D11): Holderbaum and Gmehling's Table 3
// (the gases' R and Q) and Table 4 (their 20 pairs, 40 directions), and
// Horstmann et al.'s Table 1 (eight subgroups) and Table 2 (75 pairs).
// Every Horstmann value is the table's; of Holderbaum and Gmehling's, all
// but the fixture's seven `kept`, each named in step 0's "The papers": six
// later revisions (H₂S–CH₄, N₂–CH₂ and H₂–CH₂, both ways) and CO–CH₄'s a
// (71.623 printed, 1.6233 in thermo and Clapeyron, unsettled); and CH₄'s r,
// 1.1292 in the table for the paper's 1.129.
fn test_psrk_table_against_the_papers() {
	f := psrk_fixture()!
	t := psrk_table(f.table)
	for g in f.holderbaum1991.table3 {
		s := t.subgroups[g.id] or { panic('no subgroup ${g.id}') }
		dr := if g.name == 'CH4' { 3e-4 } else { 0.0 }
		assert math.abs(s.r - g.r) <= dr + 1e-12 && math.abs(s.q - g.q) <= 1e-12, '${g.name}: ${s.r}, ${s.q}'
	}
	mut kept := 0
	for p in f.holderbaum1991.table4 {
		for d in [[p.i, p.j], [p.j, p.i]] {
			fw := d[0] == p.i
			paper := if fw { [p.a_ij, p.b_ij, p.c_ij] } else { [p.a_ji, p.b_ji, p.c_ji] }
			ia := t.interactions[activity.interaction_key(d[0], d[1])] or {
				panic('no ${d[0]}–${d[1]}')
			}
			ours := [ia.a, ia.b, ia.c]
			if worst_rel(ours, paper) <= 1e-12 || ours == paper {
				continue
			}
			k := f.kept.filter(it.i == d[0] && it.j == d[1])
			assert k.len == 1 && k[0].table == ours && k[0].paper == paper, '${d}: ${ours} against ${paper}'
			kept++
		}
	}
	assert kept == 7 && f.kept.len == 7
	for s in f.horstmann2005.table1 {
		g := t.subgroups[s.id] or { panic('no subgroup ${s.id}') }
		assert g.main == s.main && g.r == s.r && g.q == s.q, s.name
	}
	for p in f.horstmann2005.table2 {
		for d in [[p.i, p.j], [p.j, p.i]] {
			vals := if d[0] == p.i { p.ij } else { p.ji }
			ia := t.interactions[activity.interaction_key(d[0], d[1])] or {
				panic('no ${d[0]}–${d[1]}')
			}
			ours := [ia.a, ia.b, ia.c]
			for k, v in vals {
				if x := v {
					assert ours[k] == x, '${d}: ${ours} against ${vals}'
				}
			}
		}
	}
}

// PSRK against thermo 0.6.1's PSRK (criterion 5, within 1e-10), on the
// same table: its UNIFAC's ln γ with their T-derivatives, its a·α with
// theirs, b and the volume roots (thermo has no fugacities:
// test_against_mpmath holds ln φ). a = Q·RT/n², a_T = R(Q + T·Q_T)/n², a_TT
// = R(2Q_T + T·Q_TT)/n². Thermo's A₁ is ln(1.1/2.1) = −0.6466271649…,
// Holderbaum and Gmehling's u = 1.1 unrounded, where the paper prints
// −0.64663 (D11's): so the comparison takes thermo's, and the printed one
// moves a·α by 5.6e-7 of itself. Measured: a·α and b 2.6e-15, the roots
// 4.4e-16, ln γ 1.9e-14.
fn test_psrk_against_thermo() {
	f := psrk_fixture()!
	table := psrk_table(f.table)
	mut worst := []f64{len: 3}
	mut a_printed := 0.0
	for s in f.states {
		comps := s.comps.map(thermo.Component{
			name:  it.name
			tc:    it.tc
			pc:    it.pc
			omega: 0.0
			mw:    1.0
		})
		alphas := s.comps.map(thermo.Alpha(thermo.MathiasCopeman{
			c1: it.c1
			c2: it.c2
			c3: it.c3
		}))
		ge := activity.new_unifac(table, s.comps.map(it.name), s.comps.map(groups_of(it.groups)))!
		printed := ge_cubic(thermo.new_cubic(.srk, comps, alphas: alphas)!, ge, .psrk)!
		m := GeCubic{
			...printed
			q1: math.log(1.1 / 2.1)
		}
		pa := printed.mix(s.t, s.x, 0)!
		a_printed = math.max(a_printed, math.abs(pa.q * thermo.r_gas * s.t / s.a_alpha - 1.0))
		mut w := ge.work()
		activity.eval(ge, s.t, s.x, .t, mut w)!
		for pair in [[w.ln_gamma, s.ln_gamma], [w.dt, s.dln_gamma_dt], [w.dtt, s.d2ln_gamma_dt2]] {
			d := worst_rel(pair[0], pair[1])
			assert d <= 1e-10, '${s.comps.map(it.name)}: ${pair[0]} against ${pair[1]}'
			worst[2] = math.max(worst[2], d)
		}
		mx := m.mix(s.t, s.x, 2)!
		r := thermo.r_gas
		ours := [mx.q * r * s.t, r * (mx.q + s.t * mx.q_t), r * (2.0 * mx.q_t + s.t * mx.q_tt),
			mx.b]
		theirs := [s.a_alpha, s.da_alpha_dt, s.d2a_alpha_dt2, s.b]
		for k in 0 .. 4 {
			d := math.abs(ours[k] - theirs[k]) / math.abs(theirs[k])
			assert d <= 1e-10, '${s.comps.map(it.name)}: ${ours[k]} against ${theirs[k]}'
			worst[0] = math.max(worst[0], d)
		}
		mut roots := []f64{}
		for root in [thermo.Root.liquid, .vapor] {
			st := thermo.solve_tp(&m, s.t, s.p, s.x, root)!
			if roots.len == 0 || math.abs(st.v / roots.last() - 1.0) > 1e-9 {
				roots << st.v
			}
		}
		assert roots.len == s.volumes.len, '${s.comps.map(it.name)}: ${roots} against ${s.volumes}'
		for k, v in roots {
			d := math.abs(v / s.volumes[k] - 1.0)
			assert d <= 1e-10, '${s.comps.map(it.name)}: ${v} against ${s.volumes[k]}'
			worst[1] = math.max(worst[1], d)
		}
	}
	println('PSRK against thermo: a·α and b ${worst[0]}, roots ${worst[1]}, ln γ ${worst[2]}; A₁ printed moves a·α ${a_printed}')
}

// F is homogeneous of degree 1 in (V, n): at (λV, λn) F and F_T scale by
// λ, F_V, F_n and their T-derivatives stay, and the second derivatives in
// V and n scale by 1/λ (every fixture state has Σn = 1, so this is what
// holds n's scale). λ = 2 is exact in binary, so every step scales without
// rounding: held within 1e-15. Measured: 0, every number its bits.
fn test_homogeneous() {
	f := mix_fixture()!
	table := psrk_table(psrk_fixture()!.table)
	lam := 2.0
	mut worst := 0.0
	for c in f.cases {
		m := model_of(c, table)!
		for s in c.states {
			a := m.residual2(s.t, s.v, s.n)
			b := m.residual2(s.t, lam * s.v, s.n.map(lam * it))
			for pair in [
				[[b.f / lam, b.f_t / lam, b.f_tt / lam], [a.f, a.f_t, a.f_tt]],
				[[b.f_v, b.f_tv], [a.f_v, a.f_tv]],
				[[b.f_vv * lam], [a.f_vv]],
				[b.f_n, a.f_n],
				[b.f_tn, a.f_tn],
				[b.f_vn.map(it * lam), a.f_vn],
				[b.f_nn.map(it * lam), a.f_nn],
			] {
				w := worst_rel(pair[0], pair[1])
				assert w <= 1e-15, '${c.name} at ${s.t} K: ${pair[0]} against ${pair[1]}'
				worst = math.max(worst, w)
			}
		}
	}
	println('homogeneity: ${worst}')
}

// Λ = ln((1 + δ₁)/(1 + δ₂))/(δ₁ − δ₂), Huron and Vidal's constant: ln 2 for
// SRK, ln((2 + √2)/(2 − √2))/(2√2) for PR, and its limit 1/(1 + δ) for van
// der Waals (δ₁ = δ₂ = 0), 1; HV's q₁ and Wong–Sandler's C are −Λ. And the
// covolume is Σnᵢbᵢ.
fn test_lambda_and_covolume() {
	comps := [thermo.Component{
		name:  'a'
		tc:    400.0
		pc:    4e6
		omega: 0.2
		mw:    0.05
	}, thermo.Component{
		name:  'b'
		tc:    500.0
		pc:    3e6
		omega: 0.3
		mw:    0.07
	}]
	one := activity.plain('1', 'τ')!
	nrtl := activity.new_nrtl(['a', 'b'], [
		activity.NrtlPair{0, 1, one, one, activity.plain('0.3', 'α')!},
	])!
	s2 := math.sqrt2
	for kind, want in {
		thermo.CubicKind.srk: math.ln2
		.pr:                  math.log((2.0 + s2) / (2.0 - s2)) / (2.0 * s2)
		.vdw:                 1.0
	} {
		cubic := thermo.new_cubic(kind, comps)!
		h := ge_cubic(cubic, nrtl, .hv)!
		assert math.abs(h.lambda - want) <= 4e-16 && h.q1 == -h.lambda, '${kind}: ${h.lambda}'
		if kind != .vdw {
			w := ge_cubic(cubic, nrtl, .ws)!
			assert w.q1 == -h.lambda
		}
		n := [0.3, 1.4]
		assert h.min_volume(n) == numeric.dot(n, cubic.b)
		assert h.min_volume(n) == cubic.min_volume(n)
	}
	// MHV1's q₁ by cubic.
	for kind, q in {
		thermo.CubicKind.srk: -0.593
		.pr:                  -0.53
		.vdw:                 -0.85
	} {
		assert ge_cubic(thermo.new_cubic(kind, comps)!, nrtl, .mhv1)!.q1 == q
	}
	m2 := ge_cubic(thermo.new_cubic(.srk, comps)!, nrtl, .mhv2)!
	assert m2.q1 == -0.478 && m2.q2 == -0.0047
	assert psrk_a1 == -0.64663
}

// What a rule refuses at a state, with why: a temperature that isn't
// positive, a Wong–Sandler kᵢⱼ that isn't finite at T, and a Wong–Sandler
// B that isn't positive. That last: with NRTL's α = 0.1 and τ = 8, gᴱ is
// 2.5 at x = 0.5, so W = Σnᵢαᵢ + gᴱ/C falls below n while every
// cᵢ = bᵢ(1 − αᵢ) is negative (αᵢ just above 1, at 600 to 850 K): D < 0 < E.
fn test_state_refusals() {
	comps := [thermo.Component{
		name:  'a'
		tc:    400.0
		pc:    4e6
		omega: 0.2
		mw:    0.05
	}, thermo.Component{
		name:  'b'
		tc:    500.0
		pc:    3e6
		omega: 0.3
		mw:    0.07
	}]
	pr := thermo.new_cubic(.pr, comps)!
	one := activity.plain('1', 'τ')!
	nrtl := activity.new_nrtl(['a', 'b'], [
		activity.NrtlPair{0, 1, one, one, activity.plain('0.3', 'α')!},
	])!
	h := ge_cubic(pr, nrtl, .mhv1)!
	for t in [-1.0, 0.0, math.nan(), math.inf(1)] {
		if mx := h.mix(t, [0.5, 0.5], 2) {
			assert false, '${t} K: B ${mx.b}'
		} else {
			assert err is MixingError && err.msg().starts_with('MHV1: a temperature'), err.msg()
		}
	}
	k := activity.plain('ln(T/(400 K) - 1)', 'k')!
	w := ge_cubic(pr, nrtl, .ws, pairs: [WsPair{0, 1, k}])!
	w.mix(500.0, [0.5, 0.5], 2)!
	if mx := w.mix(350.0, [0.5, 0.5], 2) {
		assert false, 'a NaN kᵢⱼ: B ${mx.b}'
	} else {
		assert err.msg().contains('kᵢⱼ'), err.msg()
	}
	assert math.is_nan(w.residual2(350.0, 1e-3, [0.5, 0.5]).f)
	eight := activity.plain('8', 'τ')!
	strong := activity.new_nrtl(['a', 'b'], [
		activity.NrtlPair{0, 1, eight, eight, activity.plain('0.1', 'α')!},
	])!
	ws := ge_cubic(pr, strong, .ws)!
	mut found := false
	for t in [500.0, 550.0, 600.0, 650.0, 700.0, 750.0, 800.0, 850.0, 900.0] {
		ws.mix(t, [0.5, 0.5], 0) or {
			assert err.msg().contains('no phase'), err.msg()
			found = true
			assert math.is_nan(ws.residual(t, 1e-3, [0.5, 0.5]).f_v)
		}
	}
	assert found, 'no state with B ≤ 0'
}
