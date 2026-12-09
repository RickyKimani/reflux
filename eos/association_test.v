// Internal test (module eos): the hyper-dual numbers, and Wertheim's
// association term against mpmath's (testdata/m12_association.json,
// tools/gen_m12_association.py), its fractions against their closed form
// from vanishing density to a fully associated liquid, and its refusals
// (M12 step 2, criterion 2).
module eos

import expr
import json2
import math
import numeric
import os
import quantity
import rand

// Hyper-duals give a formula's first derivatives and mixed second
// derivative exactly: against numeric.Jet along one direction (both ε the
// same), and against a closed form's mixed partial.
fn test_hyper_duals() {
	for x in [0.3, 1.7, 42.0] {
		h := Hd{x, 1.0, 1.0, 0.0}
		j := numeric.along(x)
		fh := (h.exp() * h.log() / h.sqrt() + h.pow(2.5) - h.inv().scale(3.0)).add(1.0)
		fj := j.exp() * j.log() / j.sqrt() + j.pow(2.5) - numeric.constant(3.0) / j + numeric.constant(1.0)
		assert math.abs(fh.re - fj.v) <= 1e-15 * math.abs(fj.v)
		assert math.abs(fh.e1 - fj.d) <= 1e-14 * math.abs(fj.d)
		assert math.abs(fh.e2 - fj.d) <= 1e-14 * math.abs(fj.d)
		assert math.abs(fh.e12 - fj.dd) <= 1e-14 * math.abs(fj.dd)
	}
	// f(x, y) = x·y²/(x + y): ∂²f/∂x∂y = 2xy(x + y)⁻² ... written out:
	// f_x = y³/(x + y)², f_xy = (3y²(x + y) − 2y³)/(x + y)³.
	x, y := 0.7, 2.3
	f := Hd{x, 1.0, 0.0, 0.0} * Hd{y, 0.0, 1.0, 0.0} * Hd{y, 0.0, 1.0, 0.0} / (Hd{x, 1.0, 0.0, 0.0} +
		Hd{y, 0.0, 1.0, 0.0})
	s := x + y
	assert math.abs(f.e1 - y * y * y / (s * s)) <= 1e-15
	assert math.abs(f.e12 - (3.0 * y * y * s - 2.0 * y * y * y) / (s * s * s)) <= 1e-15
}

struct AssocComp {
	name string
	na   int
	nb   int
	nc   int
	b    f64
	eps  f64
	beta f64
}

struct AssocPair {
	i    int
	j    int
	eps  string
	beta string
}

struct AssocState {
	t    f64 @[json: 'T']
	v    f64 @[json: 'V']
	n    []f64
	x    []f64 @[json: 'X']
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

struct AssocCase {
	name   string
	comps  []AssocComp
	rule   string
	pairs  []AssocPair
	states []AssocState
}

struct AssocFixture {
	cases []AssocCase
}

// ToyCpa is association on CPA's contact value, the fixture's model:
// Δᵢⱼ = g·Kᵢⱼ(T), g = 1/(1 − 1.9η), η = Σnᵢbᵢ/(4V), sᵢⱼ = (bᵢ + bⱼ)/2.
struct ToyCpa {
	a    Association
	b    []f64
	size []f64
}

fn toy_cpa(c AssocCase) !ToyCpa {
	mut comps := []AssocComponent{}
	mut b := []f64{}
	for x in c.comps {
		comps << AssocComponent{Sites{x.na, x.nb, x.nc}, x.eps, x.beta}
		b << x.b
	}
	mut pairs := []CrossPair{}
	for p in c.pairs {
		pairs << CrossPair{
			i:    p.i
			j:    p.j
			eps:  param(p.eps, expr.Definitions{}, quantity.Dimension.temperature.dim(), 'ε/R')!
			beta: param(p.beta, expr.Definitions{}, quantity.Dim{}, 'β')!
		}
	}
	nc := b.len
	return ToyCpa{
		a:    association(comps, if c.rule == 'ecr' { Rule.ecr } else { Rule.cr1 }, pairs)!
		b:    b
		size: []f64{len: nc * nc, init: 0.5 * (b[index / nc] + b[index % nc])}
	}
}

fn (m &ToyCpa) delta(t Hd, v Hd, n []Hd) []Hd {
	mut bs := hd(0.0)
	for i, x in n {
		bs = bs + x.scale(m.b[i])
	}
	g := (bs / v).scale(-1.9 / 4.0).add(1.0).inv()
	return m.a.strengths(t, m.size).map(it * g)
}

struct ToyAt {
	m &ToyCpa
	x []f64
}

fn (m &ToyCpa) prepare(t f64, v f64, n []f64) !ToyAt {
	d := m.delta(hd(t), hd(v), n.map(hd(it))).map(it.re)
	return ToyAt{m, m.a.solve(v, n, d)!}
}

fn (w ToyAt) f_hd(t Hd, v Hd, n []Hd) Hd {
	return w.m.a.energy(v, n, w.m.delta(t, v, n), w.x) or { hd_nan() }
}

// worst_rel is the largest |a − b| over the largest |b| of the family:
// each derivative family (F_n, F_nn, …) relative to its own size.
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

// X, F and F's derivatives against mpmath's, for each scheme, CR-1, ECR,
// solvation (a cross β in T among them), an inert component and an absent
// one. X and F within 1e-12 (criterion 2); every derivative within 1e-12
// of its family's size: the hyper-duals carry no step, and X's derivatives
// come from one solve with Q_XX. Measured: X 6.0e-16, F 1.2e-14, the
// derivatives 2.6e-14 at worst.
fn test_against_mpmath() {
	data := json2.decode[AssocFixture](os.read_file(os.join_path(@VMODROOT, 'testdata',
		'm12_association.json'))!)!
	mut worst := []f64{len: 3}
	for c in data.cases {
		m := toy_cpa(c)!
		for s in c.states {
			w := m.prepare(s.t, s.v, s.n)!
			assert w.x.len == s.x.len
			wx := worst_rel(w.x, s.x)
			r := residual2_of(w, s.t, s.v, s.n)
			wf := worst_rel([r.f], [s.f])
			mut wd := 0.0
			for pair in [[[r.f_t], [s.f_t]], [[r.f_v], [s.f_v]], [r.f_n, s.f_n], [[r.f_tt], [s.f_tt]],
				[[r.f_tv], [s.f_tv]], [[r.f_vv], [s.f_vv]], [r.f_tn, s.f_tn], [r.f_vn, s.f_vn],
				[r.f_nn, s.f_nn]] {
				wd = math.max(wd, worst_rel(pair[0], pair[1]))
			}
			assert wx <= 1e-12, '${c.name} at ${s.t} K, ${s.v} m³: X ${w.x} against ${s.x}'
			assert wf <= 1e-12, '${c.name} at ${s.t} K, ${s.v} m³: F ${r.f} against ${s.f}'
			assert wd <= 1e-12, '${c.name} at ${s.t} K, ${s.v} m³: a derivative off by ${wd}'
			// residual_of's fewer sweeps give the same first derivatives.
			r1 := residual_of(w, s.t, s.v, s.n)
			assert worst_rel(r1.f_n, r.f_n) <= 1e-14 && worst_rel([r1.f_t, r1.f_vv], [
				r.f_t,
				r.f_vv,
			]) <= 1e-14
			worst[0] = math.max(worst[0], wx)
			worst[1] = math.max(worst[1], wf)
			worst[2] = math.max(worst[2], wd)
		}
	}
	println('association against mpmath (X, F, derivatives): ${worst}')
}

// A pure 2B or 1A component's fractions have a closed form, X =
// 2/(1 + √(1 + 4k)) with k = ρΔ: from vanishing density (k = 1e-12, X = 1
// to rounding) to a fully associated liquid (k = 1e12, X = 1e-6), and F =
// n(ln X − X/2 + 1/2) per site to 1e-13. 1A's X is its closed form to
// rounding. 2B's donors and acceptors aren't: Q's curvature along X_A − X_B
// is 1/X² − k ≈ 2√k, against 1/X² ≈ k along X_A + X_B, so rounding leaves
// X_A and X_B apart by up to ε·√k of X, equal and opposite (measured: 0.42
// ε√k at k = 1e11), which F, stationary, doesn't feel.
fn test_closed_form() {
	for sites in [scheme(.s2b), scheme(.s1a)] {
		a := association([AssocComponent{sites, 2000.0, 0.02}], .cr1, [])!
		mut worst := 0.0 // of X, in units of ε·(1 + √k) for 2B, of ε for 1A
		for e in -24 .. 25 {
			k := math.pow(10.0, 0.5 * f64(e))
			v := 1e-4
			n := [1.0]
			x := a.solve(v, n, [k * v])!
			want := 2.0 / (1.0 + math.sqrt(1.0 + 4.0 * k))
			unit := if sites.nc > 0 {
				2.220446049250313e-16
			} else {
				2.220446049250313e-16 * (1.0 +
					math.sqrt(k))
			}
			for xi in x {
				worst = math.max(worst, math.abs(xi - want) / want / unit)
			}
			f := a.energy(hd(v), [hd(1.0)], [hd(k * v)], x)!
			m := f64(sites.na + sites.nb + sites.nc)
			fw := m * (math.log(want) - 0.5 * want + 0.5)
			assert math.abs(f.re - fw) <= 1e-13 * math.max(1.0, math.abs(fw)), 'k = ${k}: F ${f.re} against ${fw}'
		}
		assert worst <= 2.0, '${sites}: X off by ${worst} units'
	}
}

// Sites' layouts, the groups' order, and what doesn't associate.
fn test_schemes_and_groups() {
	assert scheme(.s4c) == Sites{2, 2, 0}
	assert scheme(.s3b) == Sites{1, 2, 0}
	a := association([AssocComponent{scheme(.s4c), 2000.0, 0.07}, AssocComponent{Sites{}, 0.0, 0.0},
		AssocComponent{Sites{0, 1, 0}, 0.0, 0.0}], .cr1,
		[])!
	assert a.groups.len == 3
	assert a.groups[0] == Group{0, 0, 2.0} && a.groups[1] == Group{0, 1, 2.0}
	assert a.groups[2] == Group{2, 1, 1.0}
	// The acceptor-only component bonds with nothing without a cross pair.
	k := a.strengths(hd(300.0), []f64{len: 9, init: 1e-5})
	assert k[0].re > 0.0 && k[2].re == 0.0 && k[8].re == 0.0
	x := a.solve(1e-4, [0.5, 0.3, 0.2], k.map(it.re))!
	assert x[2] == 1.0
	inert := association([AssocComponent{Sites{}, 0.0, 0.0}], .cr1, [])!
	assert !inert.associates()
}

fn test_refusals() {
	sb := AssocComponent{scheme(.s2b), 2000.0, 0.02}
	acc := AssocComponent{Sites{0, 1, 0}, 0.0, 0.0}
	b := param('0.05', expr.Definitions{}, quantity.Dim{}, 'β')!
	e := param('1000 K', expr.Definitions{}, quantity.Dimension.temperature.dim(), 'ε/R')!
	assert_refused([AssocComponent{scheme(.s2b), 0.0, 0.02}], []CrossPair{}, 'must be positive')
	assert_refused([AssocComponent{Sites{-1, 1, 0}, 2000.0, 0.02}], []CrossPair{}, 'negative count')
	assert_refused([AssocComponent{scheme(.s2b), 2000.0, math.nan()}], []CrossPair{}, 'finite')
	assert_refused([sb, acc], [CrossPair{0, 0, e, b}], 'two different')
	assert_refused([sb, acc], [CrossPair{0, 2, e, b}], 'two different')
	assert_refused([sb, acc], [CrossPair{0, 1, e, b}, CrossPair{1, 0, e, b}], 'two cross pairs')
	assert_refused([acc, acc], [CrossPair{0, 1, e, b}], "can't bond")
	a := association([sb], .cr1, [])!
	for bad in [[-1e-5], [math.nan()], [math.inf(1)]] {
		a.solve(1e-4, [1.0], bad) or {
			assert err.msg().contains('strength')
			continue
		}
		assert false, 'Δ = ${bad} was taken'
	}
	a.solve(0.0, [1.0], [1e-5]) or { assert err.msg().contains('V must be') }
	a.solve(1e-4, [1.0, 1.0], [1e-5]) or { assert err.msg().contains('components') }
}

fn assert_refused(comps []AssocComponent, pairs []CrossPair, why string) {
	association(comps, .cr1, pairs) or {
		assert err.msg().contains(why), err.msg()
		return
	}
	assert false, '${comps} ${pairs} was taken'
}

// mass_action is the worst |Xᵍ(1 + Σ_h c_gh·(nʰmʰ/V)·XʰΔᵍʰ) − 1| over the
// groups present, from scratch.
fn mass_action(a Association, v f64, n []f64, delta []f64, x []f64) f64 {
	nc := n.len
	mut worst := 0.0
	for g, gr in a.groups {
		if n[gr.comp] == 0.0 {
			continue
		}
		mut s := 0.0
		for h, hr in a.groups {
			kinds := (gr.kind == 0 && hr.kind == 1) || (gr.kind == 1 && hr.kind == 0)
				|| (gr.kind == 2 && hr.kind == 2)
			if kinds && delta[gr.comp * nc + hr.comp] > 0.0 {
				s += n[hr.comp] * hr.m * x[h] * delta[gr.comp * nc + hr.comp] / v
			}
		}
		worst = math.max(worst, math.abs(x[g] * (1.0 + s) - 1.0))
	}
	return worst
}

// Every scheme from vanishing density to a fully associated liquid, ρΔ from
// 1e-12 to 1e12 at every twentieth of a decade, and 2,000 seeded mixtures of
// two to four components (any scheme, a component absent at times, each
// pair's Δ anywhere in 24 decades): each solves, and meets the mass action
// law from scratch to 1e-9. Before Newton ran on scaled X, 3B refused from
// ρΔ = 1e8 (its Hessian's 1/X² 1e16 times the rest) and 2B and 4C near 1e12
// (their rounding, ε√(ρΔ), above the old 1e-10 stop).
fn test_solves_everywhere() {
	for sites in [scheme(.s1a), scheme(.s2b), scheme(.s3b), scheme(.s4c)] {
		a := association([AssocComponent{sites, 2000.0, 0.02}], .cr1, [])!
		for e in -240 .. 241 {
			k := math.pow(10.0, 0.05 * f64(e))
			x := a.solve(1e-4, [1.0], [k * 1e-4]) or {
				assert false, '${sites} at ρΔ = ${k}: ${err.msg()}'
				continue
			}
			r := mass_action(a, 1e-4, [1.0], [k * 1e-4], x)
			assert r <= 1e-9, '${sites} at ρΔ = ${k}: the mass action law missed by ${r}'
		}
	}
	rand.seed([u32(7), 11])
	schemes := [scheme(.s1a), scheme(.s2b), scheme(.s3b), scheme(.s4c)]
	for _ in 0 .. 2000 {
		nc := 2 + rand.intn(3)!
		mut comps := []AssocComponent{}
		for _ in 0 .. nc {
			comps << AssocComponent{schemes[rand.intn(4)!], 1000.0 + 3000.0 * rand.f64(), 0.001 +
				0.1 * rand.f64()}
		}
		a := association(comps, .cr1, [])!
		mut n := []f64{len: nc, init: math.pow(10.0, -6.0 * rand.f64())}
		if rand.f64() < 0.2 {
			n[0] = 0.0
		}
		mut d := []f64{len: nc * nc}
		for i in 0 .. nc {
			for j in i .. nc {
				x := math.pow(10.0, -12.0 + 24.0 * rand.f64()) * 1e-4
				d[i * nc + j] = x
				d[j * nc + i] = x
			}
		}
		x := a.solve(1e-4, n, d) or {
			assert false, '${comps} at n = ${n}, Δ = ${d}: ${err.msg()}'
			continue
		}
		r := mass_action(a, 1e-4, n, d, x)
		assert r <= 1e-9, '${comps} at n = ${n}, Δ = ${d}: the mass action law missed by ${r}'
	}
}
