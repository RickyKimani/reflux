// Internal test (module eos): CPA against mpmath's and teqp's
// (testdata/m12_cpa.json, tools/gen_m12_cpa.py), its volume function, its
// volume roots by a brute-force scan (D6's floor), and Kontogeorgis et
// al.'s pure compounds against ChemSep's correlations (M12 step 3,
// criteria 2 and 3).
module eos

import components
import expr
import json2
import math
import os
import quantity
import thermo

struct CpaComp {
	name string
	tc   f64
	a0   f64
	b    f64
	c1   f64
	eps  f64
	beta f64
	na   int
	nb   int
	nc   int
}

struct CpaCross {
	i    int
	j    int
	eps  string
	beta string
}

struct CpaKij {
	i int
	j int
	k string
}

struct TeqpAr {
	ar00 f64 @[json: 'Ar00']
	ar10 f64 @[json: 'Ar10']
	ar01 f64 @[json: 'Ar01']
	ar20 f64 @[json: 'Ar20']
	ar11 f64 @[json: 'Ar11']
	ar02 f64 @[json: 'Ar02']
}

struct CpaState {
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
	teqp ?TeqpAr
}

struct CpaCase {
	name   string
	comps  []CpaComp
	rule   string
	kij    []CpaKij
	cross  []CpaCross
	states []CpaState
}

struct CpaFixture {
	cases []CpaCase
}

// worst_rel is the largest |a − b| over the largest |b| of the family.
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

fn cpa_fixture() !CpaFixture {
	return json2.decode[CpaFixture](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm12_cpa.json'))!)!
}

fn cpa_of(c CpaCase) !Cpa {
	return cpa_made(c, false)!
}

// cpa_made is the case's fluid, its kᵢⱼ the text's expressions or plain numbers.
fn cpa_made(c CpaCase, as_number bool) !Cpa {
	mut comps := []CpaComponent{}
	for x in c.comps {
		comps << CpaComponent{
			comp:  thermo.Component{x.name, x.tc, 1e6, 0.0, 0.1}
			a0:    x.a0
			b:     x.b
			c1:    x.c1
			assoc: AssocComponent{Sites{x.na, x.nb, x.nc}, x.eps, x.beta}
		}
	}
	mut pairs := []CpaPair{}
	for p in c.kij {
		k := param(p.k, expr.Definitions{}, quantity.Dim{}, 'kᵢⱼ')!
		pairs << CpaPair{p.i, p.j, if as_number { constant(k.at(300.0).v) } else { k }}
	}
	mut cross := []CrossPair{}
	for p in c.cross {
		cross << CrossPair{
			i:    p.i
			j:    p.j
			eps:  param(p.eps, expr.Definitions{}, quantity.Dimension.temperature.dim(), 'ε/R')!
			beta: param(p.beta, expr.Definitions{}, quantity.Dim{}, 'β')!
		}
	}
	return cpa(comps, pairs, if c.rule == 'ecr' { Rule.ecr } else { Rule.cr1 }, cross)!
}

fn cpa_families(r thermo.Residual2) [][]f64 {
	return [[r.f], [r.f_t], [r.f_v], r.f_n, [r.f_tt], [r.f_tv], [r.f_vv], r.f_tn, r.f_vn, r.f_nn]
}

// F and every first and second derivative against mpmath's at 40 digits:
// each scheme, CR-1 and ECR, a kᵢⱼ in T, solvation, an inert and an absent
// component. Each within 1e-12 of its family's size (criterion 2's bound).
// Measured: see the println.
fn test_against_mpmath() {
	f := cpa_fixture()!
	mut worst := 0.0
	for c in f.cases {
		m := cpa_of(c)!
		for s in c.states {
			r := m.residual2(s.t, s.v, s.n)
			for pair in [[[r.f], [s.f]], [[r.f_t], [s.f_t]], [[r.f_v], [s.f_v]], [r.f_n, s.f_n],
				[[r.f_tt], [s.f_tt]], [[r.f_tv], [s.f_tv]], [[r.f_vv], [s.f_vv]], [r.f_tn, s.f_tn],
				[r.f_vn, s.f_vn], [r.f_nn, s.f_nn]] {
				w := worst_rel(pair[0], pair[1])
				assert w <= 1e-12, '${c.name} at ${s.t} K, ${s.v} m³: ${pair[0]} against ${pair[1]}'
				worst = math.max(worst, w)
			}
			r1 := m.residual(s.t, s.v, s.n)
			assert worst_rel([r1.f, r1.f_v, r1.f_vv, r1.f_t], [r.f, r.f_v, r.f_vv, r.f_t]) <= 1e-14
			assert worst_rel(r1.f_n, r.f_n) <= 1e-14
		}
	}
	println('CPA against mpmath: ${worst}')
}

// Acceptors alone have sites and nothing to bond with: such a compound is an inert one to
// the bit, by itself and in a mixture.
fn test_sites_with_nothing_to_bond_with() {
	comp := thermo.Component{'dimethyl ether', 400.4, 5.4e6, 0.2, 0.046}
	inert := CpaComponent{
		comp: comp
		a0:   0.8
		b:    4.6e-5
		c1:   0.7
	}
	acceptor := CpaComponent{
		...inert
		assoc: AssocComponent{Sites{0, 2, 0}, 0.0, 0.0}
	}
	for n in [[1.0], [0.3, 0.7]] {
		a := cpa([]CpaComponent{len: n.len, init: inert}, [], .cr1, [])!
		b := cpa([]CpaComponent{len: n.len, init: acceptor}, [], .cr1, [])!
		assert b.assoc.groups.len == n.len && !b.assoc.associates()
		assert cpa_families(a.residual2(350.0, 1e-4, n)) == cpa_families(b.residual2(350.0,
			1e-4, n))
	}
}

// αʳ and its (1/T, ρ) derivatives against teqp 0.23.1's CPA, Ar_nm =
// (1/T)ⁿ∂ⁿ/∂(1/T)ⁿ ρᵐ∂ᵐ/∂ρᵐ αʳ, from F at N = 1 mol: Ar10 = −T·F_T, Ar01 =
// −V·F_V, Ar20 = T²F_TT + 2T·F_T, Ar11 = TV·F_TV, Ar02 = V²F_VV + 2V·F_V.
// Pure fluids within 1e-12 of max(1, |Ar|) (criterion 3): measured 1.0e-13.
// Mixtures within 1e-10: teqp solves a mixture's fractions only to 2e-12 to
// 1.3e-11 of mpmath's (tools/gen_m12_cpa.py's notes), and its F,
// Σ(ln X − X/2 + 1/2), isn't stationary in X, so it carries that error to
// first order; mpmath's F, which test_against_mpmath holds to 1e-12, is
// teqp's for every pure fluid. Measured: 5.5e-11 (Ar20, water–methanol's
// vapour at 360 K).
fn test_against_teqp() {
	f := cpa_fixture()!
	mut worst := [0.0, 0.0]
	for c in f.cases {
		m := cpa_of(c)!
		for s in c.states {
			tq := s.teqp or { continue }
			r := m.residual2(s.t, s.v, s.n)
			mut nt := 0.0
			for x in s.n {
				nt += x
			}
			assert math.abs(nt - 1.0) <= 1e-15
			t, v := s.t, s.v
			ours := [r.f, -t * r.f_t, -v * r.f_v, t * t * r.f_tt + 2.0 * t * r.f_t, t * v * r.f_tv,
				v * v * r.f_vv + 2.0 * v * r.f_v]
			theirs := [tq.ar00, tq.ar10, tq.ar01, tq.ar20, tq.ar11, tq.ar02]
			k := if c.comps.len == 1 { 0 } else { 1 }
			for i in 0 .. 6 {
				d := math.abs(ours[i] - theirs[i]) / math.max(1.0, math.abs(theirs[i]))
				worst[k] = math.max(worst[k], d)
			}
		}
	}
	println('CPA against teqp (pure, mixtures): ${worst}')
	assert worst[0] <= 1e-12
	assert worst[1] <= 1e-10
}

// One volume function, walked from a gas to a liquid and back as the volume solver does,
// gives what the model gives at each volume alone: the association's fractions are found from
// the last volume's there and from X = 1 here. The bound grows with V over the least volume:
// ln(1 − B/V), and ln X beside it, keep B/V's digits only down to 1's. Measured: see the
// println, each over what V allows.
fn test_volume_function() {
	f := cpa_fixture()!
	mut worst := 0.0
	for c in f.cases {
		m := cpa_of(c)!
		for s in c.states {
			vf := m.volume_function(s.t, s.n)
			for k in [1e4, 30.0, 3.0, 1.0, 1.3, 1.301, 1e6, 1.0] {
				v := math.max(k * s.v, 1.01 * m.min_volume(s.n))
				d := vf.at(v)
				r := m.residual(s.t, v, s.n)
				q := vf.residual(v)
				for pair in [[[d.f], [r.f]], [[d.f_v], [r.f_v]], [[d.f_vv], [r.f_vv]],
					[[q.f_t], [r.f_t]], [q.f_n, r.f_n]] {
					w := worst_rel(pair[0], pair[1])
					allows := math.max(1.0, 1e-3 * v / m.min_volume(s.n))
					assert w <= 1e-12 * allows, '${c.name} at ${s.t} K, ${v} m³: ${pair[0]} against ${pair[1]}'
					worst = math.max(worst, w / allows)
				}
			}
		}
	}
	println('CPA, one volume function against each volume alone: ${worst}')
}

// A kᵢⱼ that's a number is worked in ahead, and one that's an expression at each T: the
// same number either way.
fn test_a_kij_as_a_number() {
	mut looked := 0
	for c in cpa_fixture()!.cases {
		if c.kij.all(it.k.contains('T')) {
			continue
		}
		m, plain := cpa_of(c)!, cpa_made(c, true)!
		for s in c.states {
			a := cpa_families(m.residual2(s.t, s.v, s.n))
			for i, family in cpa_families(plain.residual2(s.t, s.v, s.n)) {
				assert worst_rel(family, a[i]) <= 1e-12, '${c.name}, family ${i}: ${family} against ${a[i]}'
			}
		}
		looked++
	}
	assert looked >= 3
}

// Where a strength overflows, at 1 K, there's no answer and every number is NaN: never the
// fractions the search was left at. And one volume with none leaves the next one's as it was.
fn test_no_answer_is_nan() {
	mut looked := 0
	for c in cpa_fixture()!.cases {
		m := cpa_of(c)!
		if !m.assoc.associates() || c.states[0].n.any(it == 0.0) {
			continue
		}
		s := c.states[0]
		for family in cpa_families(m.residual2(1.0, s.v, s.n)) {
			assert family.all(math.is_nan(it)), '${c.name}: ${family}'
		}
		r := m.residual(1.0, s.v, s.n)
		assert r.f_n.all(math.is_nan(it)) && [r.f, r.f_t, r.f_v, r.f_vv].all(math.is_nan(it)), c.name
		vf := m.volume_function(s.t, s.n)
		first := vf.at(s.v)
		assert math.is_nan(vf.at(math.nan()).f)
		again := vf.at(s.v)
		assert math.abs(again.f - first.f) <= 1e-13 * math.abs(first.f)
		assert math.abs(again.f_vv - first.f_vv) <= 1e-12 * math.abs(first.f_vv)
		looked++
	}
	assert looked >= 3
}

// A volume near the last one takes its fractions from there: the volume solver's steps down
// to a root cost at least half of Newton's fewer than each volume by itself, and as many
// volumes. Measured: see the println.
fn test_the_last_volumes_fractions_begin_the_next() {
	mut near, mut alone, mut volumes := 0, 0, 0
	for c in cpa_fixture()!.cases {
		m := cpa_of(c)!
		if !m.assoc.associates() {
			continue
		}
		for s in c.states {
			vf := m.at_tn(s.t, s.n)
			mut v := 1.5 * s.v
			for _ in 0 .. 12 {
				v = s.v + 0.5 * (v - s.v)
				vf.at(v)
				one := m.at_tn(s.t, s.n)
				one.at(v)
				alone += one.bond.steps
				volumes++
			}
			near += vf.bond.steps
		}
	}
	println("CPA: ${f64(near) / volumes:.2f} of Newton's steps a volume from the last one's fractions, ${f64(alone) / volumes:.2f} from none")
	assert f64(near) <= 0.8 * f64(alone)
}

// Every derivative against the same F on hyper-duals (hyper.v), where nothing is
// differentiated by hand: from a hundredth above the least volume to a gas at a few pascals,
// at each fixture's compositions, its kᵢⱼ in T, solvation and absent components among them.
// The bound grows with V as test_volume_function's does. Measured: see the println.
fn test_second_opinion() {
	f := cpa_fixture()!
	mut worst := []f64{len: 10}
	mut states := 0
	for c in f.cases {
		m := cpa_of(c)!
		for s in c.states {
			for at, t in [0.7 * s.t, s.t, 1.9 * s.t] {
				// The fixtures are all of one mole.
				n := s.n.map(it * [2.6, 1.0, 0.01][at])
				for k in [1.01, 1.2, 1.7, 3.0, 12.0, 400.0, 3e5] {
					v := k * m.min_volume(n)
					ours := cpa_families(m.residual2(t, v, n))
					theirs := cpa_families(m.second_opinion(t, v, n))
					states++
					for i in 0 .. ours.len {
						w := worst_rel(ours[i], theirs[i])
						allows := math.max(1.0, 1e-3 * k)
						assert w <= 1e-11 * allows, '${c.name} at ${t} K, ${v} m³, family ${i}: ${ours[i]} against ${theirs[i]}'
						worst[i] = math.max(worst[i], w / allows)
					}
				}
			}
		}
	}
	println('CPA against hyper-duals at ${states} states (F, F_T, F_V, F_n, F_TT, F_TV, F_VV, F_Tn, F_Vn, F_nn): ${worst}')
}

// Unfloored is CPA without its Branches: the solvers' own answers, for the
// scan below D6's floor.
struct Unfloored {
	m &Cpa
}

fn (u Unfloored) components() []thermo.Component {
	return u.m.components()
}

fn (u Unfloored) min_volume(n []f64) f64 {
	return u.m.min_volume(n)
}

fn (u Unfloored) volume_function(t f64, n []f64) thermo.VolumeFunction {
	return u.m.volume_function(t, n)
}

fn (u Unfloored) residual(t f64, v f64, n []f64) thermo.Residual {
	return u.m.residual(t, v, n)
}

fn (u Unfloored) residual2(t f64, v f64, n []f64) thermo.Residual2 {
	return u.m.residual2(t, v, n)
}

// cpa_g is Gʳ/RT per mole of a pure fluid at its root V and p.
fn cpa_g(m &Cpa, t f64, v f64, p f64) f64 {
	f := m.residual(t, v, [1.0]).f
	z := p * v / (thermo.r_gas * t)
	return f + z - 1.0 - math.log(z)
}

// Every volume root of each pure compound's isotherm by a brute-force scan
// (P on 1,000 volumes from B(1 + 1e-7) to 100 m³/mol, each sign change of P
// − p bisected), at 0.10 to 1.20 of its Tc and 1 kPa to 100 MPa, against the
// solvers' stable root, on the model without its floor (D6, as for PC-SAFT
// in step 0). They miss it only at 0.10 Tc, for methanol (51 K; it melts at
// 0.34 Tc), so D6's floor is 0.15 Tc, and above it every state has a root
// and the solvers' answer is the stable one. The count of states with more
// than one root is the equation's, fixed.
fn test_roots_by_scan() {
	f := cpa_fixture()!
	mut states := 0
	mut multi := 0
	mut misses := map[string]f64{} // each compound's highest Tr with a miss
	mut rootless := 0 // states at or above the floor with no root
	for c in f.cases {
		if c.comps.len != 1 {
			continue
		}
		m := cpa_of(c)!
		u := Unfloored{&m}
		tc := c.comps[0].tc
		b := c.comps[0].b
		for it in 0 .. 23 {
			tr := 0.10 + 0.05 * f64(it)
			t := tr * tc
			grid := []f64{len: 1000, init: b + b * 1e-7 * math.pow(100.0 / (b * 1e-7), f64(index) / 999.0)}
			pv := grid.map(thermo.pressure(u, t, it, [1.0]))
			for ip in 0 .. 21 {
				p := math.pow(10.0, 3.0 + 0.25 * f64(ip))
				mut roots := []f64{}
				for i in 1 .. grid.len {
					if (pv[i - 1] > p) && (pv[i] <= p) {
						mut lo, mut hi := grid[i - 1], grid[i]
						for _ in 0 .. 200 {
							mid := 0.5 * (lo + hi)
							if thermo.pressure(u, t, mid, [1.0]) > p {
								lo = mid
							} else {
								hi = mid
							}
							if hi - lo <= 1e-15 * hi {
								break
							}
						}
						roots << 0.5 * (lo + hi)
					}
				}
				states++
				if roots.len == 0 {
					if tr >= cpa_tr_floor {
						rootless++
					}
					continue
				}
				if roots.len > 1 {
					multi++
				}
				mut best := roots[0]
				for r in roots {
					if cpa_g(&m, t, r, p) < cpa_g(&m, t, best, p) {
						best = r
					}
				}
				st := thermo.solve_tp(u, t, p, [1.0], .stable) or {
					misses[c.name] = math.max(misses[c.name], tr)
					continue
				}
				if math.abs(st.v - best) > 1e-8 * best {
					misses[c.name] = math.max(misses[c.name], tr)
				}
			}
		}
	}
	println('CPA roots by scan: ${states} states, ${multi} with more than one root; highest Tr with a miss: ${misses}')
	assert rootless == 0
	for name, tr in misses {
		assert tr < cpa_tr_floor, '${name}: the solvers miss the stable root at Tr = ${tr}'
	}
	assert misses.len == 1 && misses['methanol 2B'] == 0.1
	// 1,116: below the floor, methanol at 0.10 Tc (51 K, exp(ε/T) ≈ 1e25)
	// has 180 of the 1,000 volumes where the fractions can't be solved, P
	// NaN there (hd_nan); before hd_nan they gave a finite P from F_V's
	// zero ε part, and 21 sign changes that weren't roots (1,137).
	assert multi == 1116
	// Below the floor the model has no state, so the solvers refuse.
	m := cpa_of(f.cases[0])!
	tc := f.cases[0].comps[0].tc
	assert m.branches(0.149 * tc, [1.0]).no_state
	assert !m.branches(0.151 * tc, [1.0]).no_state
	if _ := thermo.solve_tp(&m, 0.149 * tc, 1e5, [1.0], .stable) {
		assert false, 'a state below the floor'
	}
	_ := thermo.solve_tp(&m, 0.151 * tc, 1e5, [1.0], .stable)!
}

// Kontogeorgis et al.'s pure compounds (Part 1's Table 4 and Table A2)
// against ChemSep's vapour pressure and liquid density correlations, the
// DIPPR-style data the papers fitted to, from 0.50 to 0.90 of each
// compound's Tc (ChemSep's) where the correlation was fitted. The papers
// say only that the errors are "typically <1%" (Part 1, §3.1); per compound
// they aren't printed. Each AAD is recorded as a number that can't grow.
// Below 0.5 Tc the α function leaves the data fast (methanol's Psat +13%,
// hexane's +14% at 0.45 Tc): outside the papers' fits. Hexane's inert
// parameters are Table A2's conventional ones, whose CPA form gives
// Kontogeorgis's c₁ = 0.8313 (eq A.3b), so its slope is the model's.
fn test_pure_compounds_against_chemsep() {
	f := cpa_fixture()!
	db := components.open(components.data_root(), [])!
	names := {
		'water 4C':       'water'
		'methanol 2B':    'methanol'
		'ethanol 2B':     'ethanol'
		'acetic acid 1A': 'acetic acid'
		'MEG 4C':         'ethylene glycol'
		'n-hexane inert': 'n-hexane'
	}
	// Measured, %: Psat 0.74 (acetic acid) to 2.9 (n-hexane, ethanol 2.4),
	// liquid density 0.20 to 1.5 (MEG).
	limits := {
		'water 4C':       [0.839, 0.808]
		'methanol 2B':    [0.938, 0.726]
		'ethanol 2B':     [2.41, 0.727]
		'acetic acid 1A': [0.741, 0.205]
		'MEG 4C':         [1.12, 1.49]
		'n-hexane inert': [2.87, 0.504]
	}
	for c in f.cases {
		name := names[c.name] or { continue }
		r := db.find(name)!
		ps := r.property('vapor_pressure')!
		rho := r.property('liquid_density')!
		mut m := cpa_of(c)!
		mut comps := m.comps.clone()
		comps[0] = CpaComponent{
			...comps[0]
			comp: thermo.Component{name, c.comps[0].tc, r.constants.pc or { 0.0 }, r.constants.omega or {
				0.0
			}, r.constants.mw or { 0.0 }}
		}
		m = cpa(comps, [], .cr1, [])!
		mut dp := 0.0
		mut dr := 0.0
		mut k := 0
		tce := r.constants.tc or { 0.0 }
		for i in 0 .. 9 {
			t := (0.50 + 0.05 * f64(i)) * tce
			pw := ps.at(t)
			rw := rho.at(t)
			if !pw.in_range || !rw.in_range {
				continue
			}
			p := thermo.saturation_pressure(&m, t)!
			liq := thermo.solve_tp(&m, t, p, [1.0], .liquid)!
			dp += math.abs(p / pw.value - 1.0)
			dr += math.abs(1.0 / (liq.v * rw.value) - 1.0)
			k++
		}
		aad := [100.0 * dp / k, 100.0 * dr / k]
		println('${c.name}: ${k} temperatures, AAD Psat ${aad[0]}%, ρ ${aad[1]}%')
		limit := limits[c.name] or { [0.0, 0.0] }
		assert aad[0] <= limit[0] && aad[1] <= limit[1], '${c.name}: AAD ${aad} past ${limit}'
		assert k == 9
	}
}

fn test_refusals() {
	w := CpaComponent{
		comp:  thermo.Component{'water', 647.29, 22.064e6, 0.344, 0.018}
		a0:    0.12277
		b:     1.45e-5
		c1:    0.6736
		assoc: AssocComponent{scheme(.s4c), 2003.2, 0.0692}
	}
	h := CpaComponent{
		comp: thermo.Component{'n-hexane', 522.32, 3.4874e6, 0.3, 0.086}
		a0:   2.36
		b:    1.079e-4
		c1:   0.8535
	}
	assert_cpa_refused([], [], 'at least one')
	assert_cpa_refused([CpaComponent{ ...w, a0: 0.0 }], [], 'positive, finite a₀ and b')
	assert_cpa_refused([CpaComponent{ ...w, b: math.inf(1) }], [], 'positive, finite a₀ and b')
	assert_cpa_refused([CpaComponent{ ...w, c1: math.nan() }], [], 'finite c₁')
	assert_cpa_refused([CpaComponent{
		...w
		comp: thermo.Component{'water', 0.0, 22.064e6, 0.344, 0.018}
	}], [], 'positive Tc')
	assert_cpa_refused([w, h], [CpaPair{0, 0, constant(0.1)}], 'two different')
	assert_cpa_refused([w, h], [CpaPair{0, 2, constant(0.1)}], 'two different')
	assert_cpa_refused([w, h], [CpaPair{0, 1, constant(0.1)}, CpaPair{1, 0, constant(0.1)}], 'two kᵢⱼ')
	assert_cpa_refused([CpaComponent{
		...w
		assoc: AssocComponent{scheme(.s4c), 0.0, 0.0692}
	}], [], 'must be positive')
	// Below 0.475B the contact value is negative, so X has no solution and
	// the model's answer is NaNs, which the solvers refuse.
	m := cpa([w, h], [CpaPair{0, 1, constant(0.1)}], .cr1, [])!
	n := [0.5, 0.5]
	b := m.min_volume(n)
	assert b == 0.5 * (1.45e-5 + 1.079e-4)
	r := m.residual2(400.0, 0.4 * b, n)
	assert math.is_nan(r.f) && math.is_nan(r.f_nn[3])
	assert math.is_nan(m.volume_function(400.0, n).at(0.4 * b).f_vv)
	// A model with nothing associating is SRK alone.
	srk := cpa([h], [], .cr1, [])!
	assert !srk.assoc.associates()
	s := srk.residual(400.0, 1e-3, [1.0])
	a := 2.36 * math.pow(1.0 + 0.8535 * (1.0 - math.sqrt(400.0 / 522.32)), 2.0)
	want := -math.log(1.0 - 1.079e-4 / 1e-3) - a / (thermo.r_gas * 400.0 * 1.079e-4) * math.log(1.0 +
		1.079e-4 / 1e-3)
	assert math.abs(s.f - want) <= 1e-15 * math.abs(want)
}

fn assert_cpa_refused(comps []CpaComponent, pairs []CpaPair, why string) {
	cpa(comps, pairs, .cr1, []) or {
		assert err.msg().contains(why), err.msg()
		assert err is ModelError
		return
	}
	assert false, '${comps.map(it.comp.name)} ${pairs.len} pairs was taken'
}
