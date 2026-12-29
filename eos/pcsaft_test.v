// Internal test (module eos): PC-SAFT against mpmath's, FeOS's and teqp's
// (testdata/m12_pcsaft.json, tools/gen_m12_pcsaft.py), its volume function,
// its volume roots by a brute-force scan (D6's floor), and Gross and
// Sadowski's and Esper et al.'s compounds against ChemSep's correlations
// (M12 step 4, criterion 4).
module eos

import components
import expr
import json2
import math
import os
import quantity
import thermo

struct SaftComp {
	name   string
	tc     f64
	m      f64
	sigma  f64
	eps    f64
	na     int
	nb     int
	nc     int
	eps_ab f64
	kappa  f64
}

struct SaftCross {
	i    int
	j    int
	eps  string
	beta string
}

struct SaftKij {
	i int
	j int
	k string
}

struct SaftAr {
	ar00 f64 @[json: 'Ar00']
	ar10 f64 @[json: 'Ar10']
	ar01 f64 @[json: 'Ar01']
	ar20 f64 @[json: 'Ar20']
	ar11 f64 @[json: 'Ar11']
	ar02 f64 @[json: 'Ar02']
}

// SaftDerivs is F and its derivatives, as mpmath and FeOS give them.
struct SaftDerivs {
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

struct SaftState {
	t       f64 @[json: 'T']
	v       f64 @[json: 'V']
	n       []f64
	f       f64
	f_t     f64
	f_v     f64
	f_n     []f64
	f_tt    f64
	f_tv    f64
	f_vv    f64
	f_tn    []f64
	f_vn    []f64
	f_nn    []f64
	feos    ?SaftDerivs
	mp_feos ?SaftDerivs
	teqp    ?SaftAr
}

struct SaftCase {
	name   string
	comps  []SaftComp
	kij    []SaftKij
	cross  []SaftCross
	states []SaftState
}

struct SaftFixture {
	cases []SaftCase
}

// saft_rel is the largest |a − b| over the largest |b| of the family.
fn saft_rel(a []f64, b []f64) f64 {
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

fn saft_fixture() !SaftFixture {
	return json2.decode[SaftFixture](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm12_pcsaft.json'))!)!
}

fn saft_component(x SaftComp) PcSaftComponent {
	return PcSaftComponent{
		comp:  thermo.Component{x.name, x.tc, 1e6, 0.0, 0.1}
		m:     x.m
		sigma: x.sigma
		eps:   x.eps
		assoc: AssocComponent{Sites{x.na, x.nb, x.nc}, x.eps_ab, x.kappa}
	}
}

fn saft_of(c SaftCase) !PcSaft {
	return saft_made(c, false)!
}

// saft_made is the case's fluid, its kᵢⱼ the text's expressions or plain numbers.
fn saft_made(c SaftCase, as_number bool) !PcSaft {
	comps := c.comps.map(saft_component(it))
	mut pairs := []PcSaftPair{}
	for p in c.kij {
		k := param(p.k, expr.Definitions{}, quantity.Dim{}, 'kᵢⱼ')!
		pairs << PcSaftPair{p.i, p.j, if as_number { constant(k.at(300.0).v) } else { k }}
	}
	mut cross := []CrossPair{}
	for p in c.cross {
		cross << CrossPair{
			i:    p.i
			j:    p.j
			eps:  param(p.eps, expr.Definitions{}, quantity.Dimension.temperature.dim(), 'εᴬᴮ/k')!
			beta: param(p.beta, expr.Definitions{}, quantity.Dim{}, 'κᴬᴮ')!
		}
	}
	return pcsaft(comps, pairs, cross)!
}

fn saft_families(r thermo.Residual2) [][]f64 {
	return [[r.f], [r.f_t], [r.f_v], r.f_n, [r.f_tt], [r.f_tv], [r.f_vv], r.f_tn, r.f_vn, r.f_nn]
}

fn saft_expected(s SaftDerivs) [][]f64 {
	return [[s.f], [s.f_t], [s.f_v], s.f_n, [s.f_tt], [s.f_tv], [s.f_vv], s.f_tn, s.f_vn, s.f_nn]
}

// F and every first and second derivative against mpmath's at 40 digits,
// on Table 1's universal constants: alkanes and CO₂, 2B fluids, Esper's
// 1A2B and κ on its bound, an acceptor-only compound with and without a
// solvation pair, kᵢⱼ constant and in T, an absent component. Each within
// 1e-12 of its family's size (criterion 4). Measured: see the println.
fn test_against_mpmath() {
	f := saft_fixture()!
	mut worst := 0.0
	for c in f.cases {
		m := saft_of(c)!
		for s in c.states {
			r := m.residual2(s.t, s.v, s.n)
			ours := saft_families(r)
			theirs := saft_expected(SaftDerivs{s.f, s.f_t, s.f_v, s.f_n, s.f_tt, s.f_tv, s.f_vv, s.f_tn, s.f_vn, s.f_nn})
			for k in 0 .. ours.len {
				w := saft_rel(ours[k], theirs[k])
				assert w <= 1e-12, '${c.name} at ${s.t} K, ${s.v} m³, family ${k}: ${ours[k]} against ${theirs[k]}'
				worst = math.max(worst, w)
			}
			r1 := m.residual(s.t, s.v, s.n)
			assert saft_rel([r1.f, r1.f_v, r1.f_vv, r1.f_t], [r.f, r.f_v, r.f_vv, r.f_t]) <= 1e-14
			assert saft_rel(r1.f_n, r.f_n) <= 1e-14
		}
	}
	println('PC-SAFT against mpmath: ${worst}')
}

// Acceptors alone have sites and nothing to bond with: such a compound is an inert one to
// the bit, by itself and in a mixture.
fn test_sites_with_nothing_to_bond_with() {
	inert := PcSaftComponent{
		comp:  thermo.Component{'dimethyl ether', 400.4, 5.4e6, 0.2, 0.046}
		m:     2.3071
		sigma: 3.2528
		eps:   211.06
	}
	acceptor := PcSaftComponent{
		...inert
		assoc: AssocComponent{Sites{0, 2, 0}, 0.0, 0.0}
	}
	for n in [[1.0], [0.3, 0.7]] {
		a := pcsaft([]PcSaftComponent{len: n.len, init: inert}, [], [])!
		b := pcsaft([]PcSaftComponent{len: n.len, init: acceptor}, [], [])!
		assert b.assoc.groups.len == n.len && !b.assoc.associates()
		assert saft_families(a.residual2(350.0, 1e-4, n)) == saft_families(b.residual2(350.0,
			1e-4, n))
	}
}

// FeOS 0.11.0 against mpmath on FeOS's own universal constants, Gross's
// code's, which carry Table 1's to 13 or 14 digits (read from its library;
// tools/gen_m12_pcsaft.py). On them FeOS's F and its derivatives are
// mpmath's within 1e-12, so its difference from reflux's, up to 7e-9 of a
// liquid's ∂F/∂V, is the constants' alone. reflux keeps Table 1's (D7), as
// teqp does. Measured: see the println.
fn test_against_feos() {
	f := saft_fixture()!
	mut worst := 0.0
	mut gap := 0.0 // FeOS against reflux, for the write-up
	mut count := 0
	for c in f.cases {
		m := saft_of(c)!
		for s in c.states {
			fe := s.feos or { continue }
			mf := s.mp_feos or { panic('${c.name}: FeOS without mpmath on its constants') }
			a := saft_expected(fe)
			b := saft_expected(mf)
			ours := saft_families(m.residual2(s.t, s.v, s.n))
			for k in 0 .. a.len {
				w := saft_rel(a[k], b[k])
				assert w <= 1e-12, '${c.name} at ${s.t} K, family ${k}: FeOS ${a[k]} against ${b[k]}'
				worst = math.max(worst, w)
				gap = math.max(gap, saft_rel(ours[k], a[k]))
			}
			count++
		}
	}
	println('FeOS against mpmath on its constants: ${worst} (${count} states); reflux against FeOS: ${gap}')
	assert count >= 20
	assert gap <= 1e-8
}

// αʳ and its (1/T, ρ) derivatives against teqp 0.23.1's PC-SAFT, which has
// no association: the non-associating cases. Ar_nm from F at N = 1 mol as
// in cpa_test.v. Within 1e-12 of max(1, |Ar|) (criterion 4).
fn test_against_teqp() {
	f := saft_fixture()!
	mut worst := 0.0
	mut count := 0
	for c in f.cases {
		m := saft_of(c)!
		for s in c.states {
			tq := s.teqp or { continue }
			r := m.residual2(s.t, s.v, s.n)
			t, v := s.t, s.v
			ours := [r.f, -t * r.f_t, -v * r.f_v, t * t * r.f_tt + 2.0 * t * r.f_t, t * v * r.f_tv,
				v * v * r.f_vv + 2.0 * v * r.f_v]
			theirs := [tq.ar00, tq.ar10, tq.ar01, tq.ar20, tq.ar11, tq.ar02]
			for i in 0 .. 6 {
				worst = math.max(worst, math.abs(ours[i] - theirs[i]) / math.max(1.0, math.abs(theirs[i])))
			}
			count++
		}
	}
	println('PC-SAFT against teqp: ${worst} (${count} states)')
	assert count >= 7
	assert worst <= 1e-12
}

// One volume function, walked from a gas to a liquid and back as the volume solver does,
// gives what the model gives at each volume alone: the association's fractions are found from
// the last volume's there and from X = 1 here. The bound grows with V over the least volume:
// ln(1 − B/V), and ln X beside it, keep B/V's digits only down to 1's. Measured: see the
// println, each over what V allows.
fn test_volume_function() {
	f := saft_fixture()!
	mut worst := 0.0
	for c in f.cases {
		m := saft_of(c)!
		for s in c.states {
			vf := m.volume_function(s.t, s.n)
			for k in [1e4, 30.0, 3.0, 1.0, 1.3, 1.301, 1e6, 1.0] {
				v := math.max(k * s.v, 1.01 * m.min_volume(s.n))
				d := vf.at(v)
				r := m.residual(s.t, v, s.n)
				q := vf.residual(v)
				for pair in [[[d.f], [r.f]], [[d.f_v], [r.f_v]], [[d.f_vv], [r.f_vv]],
					[[q.f_t], [r.f_t]], [q.f_n, r.f_n]] {
					w := saft_rel(pair[0], pair[1])
					allows := math.max(1.0, 1e-3 * v / m.min_volume(s.n))
					assert w <= 1e-12 * allows, '${c.name} at ${s.t} K, ${v} m³: ${pair[0]} against ${pair[1]}'
					worst = math.max(worst, w / allows)
				}
			}
		}
	}
	println('PC-SAFT, one volume function against each volume alone: ${worst}')
}

// A kᵢⱼ that's a number is worked in ahead, and one that's an expression at each T: the
// same number either way.
fn test_a_kij_as_a_number() {
	mut looked := 0
	for c in saft_fixture()!.cases {
		if c.kij.all(it.k.contains('T')) {
			continue
		}
		m, plain := saft_of(c)!, saft_made(c, true)!
		for s in c.states {
			a := saft_families(m.residual2(s.t, s.v, s.n))
			for i, family in saft_families(plain.residual2(s.t, s.v, s.n)) {
				assert saft_rel(family, a[i]) <= 1e-12, '${c.name}, family ${i}: ${family} against ${a[i]}'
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
	for c in saft_fixture()!.cases {
		m := saft_of(c)!
		if !m.assoc.associates() || c.states[0].n.any(it == 0.0) {
			continue
		}
		s := c.states[0]
		for family in saft_families(m.residual2(1.0, s.v, s.n)) {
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
	for c in saft_fixture()!.cases {
		m := saft_of(c)!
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
	println("PC-SAFT: ${f64(near) / volumes:.2f} of Newton's steps a volume from the last one's fractions, ${f64(alone) / volumes:.2f} from none")
	assert f64(near) <= 0.8 * f64(alone)
}

// Every derivative against the same F on hyper-duals (hyper.v), where nothing is
// differentiated by hand: from a hundredth above the least volume to a gas at a few pascals,
// at each fixture's compositions, its kᵢⱼ in T, solvation and absent components among them.
// The bound grows with V as test_volume_function's does. Measured: see the println.
fn test_second_opinion() {
	f := saft_fixture()!
	mut worst := []f64{len: 10}
	mut states := 0
	for c in f.cases {
		m := saft_of(c)!
		for s in c.states {
			for at, t in [0.7 * s.t, s.t, 1.9 * s.t] {
				// The fixtures are all of one mole.
				n := s.n.map(it * [2.6, 1.0, 0.01][at])
				for k in [1.01, 1.2, 1.7, 3.0, 12.0, 400.0, 3e5] {
					v := k * m.min_volume(n)
					ours := saft_families(m.residual2(t, v, n))
					theirs := saft_families(m.second_opinion(t, v, n))
					states++
					for i in 0 .. ours.len {
						w := saft_rel(ours[i], theirs[i])
						allows := math.max(1.0, 1e-3 * k)
						assert w <= 1e-11 * allows, '${c.name} at ${t} K, ${v} m³, family ${i}: ${ours[i]} against ${theirs[i]}'
						worst[i] = math.max(worst[i], w / allows)
					}
				}
			}
		}
	}
	println('PC-SAFT against hyper-duals at ${states} states (F, F_T, F_V, F_n, F_TT, F_TV, F_VV, F_Tn, F_Vn, F_nn): ${worst}')
}

// SaftUnfloored is PC-SAFT without its Branches: the solvers' own answers,
// for the scan below D6's floor.
struct SaftUnfloored {
	m &PcSaft
}

fn (u SaftUnfloored) components() []thermo.Component {
	return u.m.components()
}

fn (u SaftUnfloored) min_volume(n []f64) f64 {
	return u.m.min_volume(n)
}

fn (u SaftUnfloored) volume_function(t f64, n []f64) thermo.VolumeFunction {
	return u.m.volume_function(t, n)
}

fn (u SaftUnfloored) residual(t f64, v f64, n []f64) thermo.Residual {
	return u.m.residual(t, v, n)
}

fn (u SaftUnfloored) residual2(t f64, v f64, n []f64) thermo.Residual2 {
	return u.m.residual2(t, v, n)
}

fn saft_g(m &PcSaft, t f64, v f64, p f64) f64 {
	f := m.residual(t, v, [1.0]).f
	z := p * v / (thermo.r_gas * t)
	return f + z - 1.0 - math.log(z)
}

// saft_pures is each compound of the fixture once, alone.
fn saft_pures(f SaftFixture) []SaftComp {
	mut seen := map[string]bool{}
	mut out := []SaftComp{}
	for c in f.cases {
		for x in c.comps {
			if !seen[x.name] {
				seen[x.name] = true
				out << x
			}
		}
	}
	return out
}

// Every volume root of each compound's isotherm by a brute-force scan (P on
// 1,000 volumes from vmin(1 + 1e-7) to 100 m³/mol, each sign change of P −
// p bisected), at 0.10 to 1.20 of its Tc (ChemSep's) and 1 kPa to 100 MPa,
// against the solvers' stable root, on the model without its floor (D6).
// Above the floor every state has a root and the solvers' answer is the
// stable one; the misses below it are recorded, as is the count of states
// with more than one root (the equation's, fixed).
fn test_roots_by_scan() {
	f := saft_fixture()!
	mut states := 0
	mut multi := 0
	mut misses := map[string]f64{}
	mut rootless := 0
	for x in saft_pures(f) {
		m := pcsaft([saft_component(x)], [], [])!
		u := SaftUnfloored{&m}
		vmin := m.min_volume([1.0])
		for it in 0 .. 23 {
			tr := 0.10 + 0.05 * f64(it)
			t := tr * x.tc
			grid := []f64{len: 1000, init: vmin + vmin * 1e-7 * math.pow(100.0 / (vmin * 1e-7),
				f64(index) / 999.0)}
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
					if tr >= pcsaft_tr_floor {
						rootless++
					}
					continue
				}
				if roots.len > 1 {
					multi++
				}
				mut best := roots[0]
				for r in roots {
					if saft_g(&m, t, r, p) < saft_g(&m, t, best, p) {
						best = r
					}
				}
				st := thermo.solve_tp(u, t, p, [1.0], .stable) or {
					misses[x.name] = math.max(misses[x.name], tr)
					continue
				}
				if math.abs(st.v - best) > 1e-8 * best {
					misses[x.name] = math.max(misses[x.name], tr)
				}
			}
		}
	}
	println('PC-SAFT roots by scan: ${states} states, ${multi} with more than one root, ${rootless} rootless at or above the floor; highest Tr with a miss: ${misses}')
	assert rootless == 0
	for name, tr in misses {
		assert tr < pcsaft_tr_floor, '${name}: the solvers miss the stable root at Tr = ${tr}'
	}
	m := saft_of(f.cases[0])!
	tc := f.cases[0].comps[0].tc
	assert m.branches((pcsaft_tr_floor - 0.001) * tc, [1.0]).no_state
	assert !m.branches((pcsaft_tr_floor + 0.001) * tc, [1.0]).no_state
	if _ := thermo.solve_tp(&m, (pcsaft_tr_floor - 0.001) * tc, 1e5, [1.0], .stable) {
		assert false, 'a state below the floor'
	}
	// A mixture's floor is on its mole-fraction mean Tc, whatever the
	// moles add to: 2, 4 and 6 mol of methane, decane and CO₂.
	mix := f.cases[2]
	assert mix.comps.len == 3
	mm := saft_of(mix)!
	nm := [2.0, 4.0, 6.0]
	mut tcm := 0.0
	for i, c in mix.comps {
		tcm += nm[i] / 12.0 * c.tc
	}
	assert mm.branches((pcsaft_tr_floor - 0.001) * tcm, nm).no_state
	assert !mm.branches((pcsaft_tr_floor + 0.001) * tcm, nm).no_state
	_ := thermo.solve_tp(&m, (pcsaft_tr_floor + 0.001) * tc, 1e5, [1.0], .stable)!
}

// The compounds' Psat and saturated liquid density against ChemSep's
// correlations from 0.50 to 0.90 of each one's Tc where the correlation was
// fitted, as cpa_test.v does, each AAD a number that can't grow, beside the
// papers' own: Gross and Sadowski 2001's Table 2 and 2002's Table 1 (AAD%
// against DIPPR and the VDI-Wärmeatlas, over their own T ranges), Esper et
// al. 2023's MARD (their supporting information's CSV, against their data).
// Measured AAD%, recorded as limits that can't grow. Most are near the
// papers'. The exceptions are ChemSep's: n-decane's correlation falls below
// the data from Tr 0.8 (data-quality.md: 37% below CoolProp's at Tr 0.95),
// where PC-SAFT stays near CoolProp (1.71 MPa at 600 K against ChemSep's
// 0.95), so its 8.1% is the correlation's; CO₂'s correlation is fitted only
// from 216 K, 4 of the 9 temperatures. Octanal's 7.1% is near Esper's own
// 6.8%.
fn test_pure_compounds_against_chemsep() {
	f := saft_fixture()!
	db := components.open(components.data_root(), [])!
	// fixture name: ChemSep's, then the paper's AAD% (Psat, ρ) and ours.
	names := {
		'methane':         'methane'
		'decane':          'n-decane'
		'carbon dioxide':  'carbon dioxide'
		'cyclohexane':     'cyclohexane'
		'butane':          'n-butane'
		'1-pentanol':      '1-pentanol'
		'water':           'water'
		'methanol':        'methanol'
		'ethanol':         'ethanol'
		'acetic acid':     'acetic acid'
		'2-ethoxyethanol': '2-ethoxyethanol'
		'2-butoxyethanol': '2-butoxyethanol'
		'octanal':         'octanal'
	}
	paper := {
		'methane':         [0.36, 0.67]
		'decane':          [0.24, 1.18]
		'carbon dioxide':  [2.78, 2.73]
		'cyclohexane':     [0.53, 3.12]
		'butane':          [0.75, 1.59]
		'1-pentanol':      [0.5, 0.52]
		'water':           [1.88, 6.83]
		'methanol':        [2.36, 2.01]
		'ethanol':         [0.99, 0.79]
		'acetic acid':     [2.12, 1.36]
		'2-ethoxyethanol': [1.44, 0.22]
		'2-butoxyethanol': [3.23, 0.27]
		'octanal':         [6.78, 0.41]
	}
	limits := {
		'methane':         [0.373, 0.240]
		'decane':          [8.11, 0.677]
		'carbon dioxide':  [2.74, 1.97]
		'cyclohexane':     [0.406, 1.24]
		'butane':          [0.115, 0.497]
		'1-pentanol':      [0.405, 0.323]
		'water':           [1.21, 5.87]
		'methanol':        [1.96, 0.345]
		'ethanol':         [1.72, 0.477]
		'acetic acid':     [2.46, 0.670]
		'2-ethoxyethanol': [3.56, 0.576]
		'2-butoxyethanol': [1.75, 0.496]
		'octanal':         [7.10, 1.82]
	}
	mut done := 0
	for x in saft_pures(f) {
		name := names[x.name] or { continue }
		r := db.find(name)!
		ps := r.property('vapor_pressure')!
		rho := r.property('liquid_density')!
		m := pcsaft([saft_component(x)], [], [])!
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
		assert k > 0
		aad := [100.0 * dp / k, 100.0 * dr / k]
		println('${x.name}: ${k} temperatures, AAD Psat ${aad[0]}%, ρ ${aad[1]}% (paper ${paper[x.name]})')
		limit := limits[x.name] or { [0.0, 0.0] }
		assert aad[0] <= limit[0] && aad[1] <= limit[1], '${x.name}: AAD ${aad} past ${limit}'
		done++
	}
	assert done == names.len
}

fn assert_saft_refused(comps []PcSaftComponent, pairs []PcSaftPair, cross []CrossPair, why string) {
	if _ := pcsaft(comps, pairs, cross) {
		assert false, 'not refused: ${why}'
	} else {
		assert err.msg().contains(why), err.msg()
	}
}

fn test_refusals() {
	w := PcSaftComponent{
		comp:  thermo.Component{'water', 647.14, 22.064e6, 0.344, 0.018}
		m:     1.0656
		sigma: 3.0007
		eps:   366.51
		assoc: AssocComponent{scheme(.s2b), 2500.7, 0.034868}
	}
	h := PcSaftComponent{
		comp:  thermo.Component{'methane', 190.56, 4.6e6, 0.011, 0.016}
		m:     1.0
		sigma: 3.7039
		eps:   150.03
	}
	assert_saft_refused([], [], [], 'at least one')
	assert_saft_refused([PcSaftComponent{ ...w, m: 0.0 }], [], [], 'positive, finite m, σ and ε/k')
	assert_saft_refused([PcSaftComponent{ ...w, sigma: math.inf(1) }], [], [], 'positive, finite m, σ and ε/k')
	assert_saft_refused([PcSaftComponent{ ...w, eps: math.nan() }], [], [], 'positive, finite m, σ and ε/k')
	assert_saft_refused([PcSaftComponent{
		...w
		comp: thermo.Component{'water', 0.0, 1e6, 0.0, 0.018}
	}], [], [], 'positive Tc')
	k := constant(0.01)
	assert_saft_refused([w, h], [PcSaftPair{0, 0, k}], [], 'two different')
	assert_saft_refused([w, h], [PcSaftPair{0, 2, k}], [], 'two different')
	assert_saft_refused([w, h], [PcSaftPair{0, 1, k}, PcSaftPair{1, 0, k}], [], 'two kᵢⱼ')
	assert_saft_refused([PcSaftComponent{
		...w
		assoc: AssocComponent{scheme(.s2b), 0.0, 0.03}
	}], [], [], 'both must be positive')
	// The size of a pair is N_A(σᵢσⱼ)^(3/2), symmetric.
	m := pcsaft([w, h], [PcSaftPair{0, 1, k}], [])!
	assert m.size[1] == m.size[2]
	assert math.abs(m.size[0] / (avogadro * 1e-30 * math.pow(3.0007, 3.0)) - 1.0) <= 1e-15
	// vmin is close packing with σ: η there is π/(3√2) on σ, below it on d.
	n := [0.5, 0.5]
	vmin := m.min_volume(n)
	packing := math.pi / 6.0 * avogadro * 1e-30 * (0.5 * 1.0656 * math.pow(3.0007, 3.0) +
		0.5 * 1.0 * math.pow(3.7039, 3.0)) / vmin
	assert math.abs(packing / close_packing - 1.0) <= 1e-15
	assert math.is_finite(m.residual(300.0, vmin, n).f)
	// No association: an inert model's F has no association term.
	inert := pcsaft([h], [], [])!
	assert !inert.assoc.associates()
	// A failed state is NaN in every part.
	bad := m.residual2(300.0, -1.0, n)
	assert math.is_nan(bad.f) && math.is_nan(bad.f_nn[3]) && math.is_nan(bad.f_tv)
}
