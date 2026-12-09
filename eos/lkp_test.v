// Internal test (module eos): Lee–Kesler–Plöcker against mpmath's
// implementation of the papers (testdata/m12_lkp.json,
// tools/gen_m12_lkp.py), the volume solvers against a brute-force scan,
// ln φ's derivatives against differences, and the refusals (M12 step 1,
// criterion 1).
module eos

import expr
import json2
import math
import numeric
import os
import quantity
import thermo

struct AlphaRow {
	fluid        string
	tr           f64
	vr           f64
	alpha        []f64
	z            f64
	z_from_alpha f64
}

struct RootRow {
	vr   f64
	z    f64
	g    f64
	g_t  f64
	g_p  f64
	g_tt f64
	g_tp f64
	g_pp f64
}

struct FluidRow {
	fluid  string
	tr     f64
	pr     f64
	roots  []f64
	liquid RootRow
	vapour RootRow
}

struct KijRow {
	a string
	b string
	k string
}

struct MixRow {
	mixture   string
	compounds []string
	tc        []f64
	pc        []f64
	omega     []f64
	kij       []KijRow
	t         f64 @[json: 'T']
	p         f64 @[json: 'P']
	n         []f64
	label     string
	tc_m      f64
	pc_m      f64
	omega_m   f64
	z         f64
	ln_phi    []f64
	h         f64
	s         f64
	cp        f64
	dt        []f64
	dp        []f64
	dn        []f64
}

struct LkpFixture {
	alpha    []AlphaRow
	fluids   []FluidRow
	mixtures []MixRow
}

fn lkp_fixture() !LkpFixture {
	return json2.decode[LkpFixture](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm12_lkp.json'))!)!
}

fn fluid_named(name string) Bwr {
	return if name == 'simple' { simple_fluid } else { reference_fluid }
}

// rel is |a − b| over the scale of b, or of 1 where b is smaller.
fn rel(a f64, b f64) f64 {
	return math.abs(a - b) / math.max(1.0, math.abs(b))
}

// Each fluid's αʳ and its derivatives are mpmath's from the paper's
// constants to rounding (criterion 1: 1e-13), and Z from αʳ is eq. 3 as
// printed.
fn test_alpha_against_mpmath() {
	f := lkp_fixture() or { panic(err) }
	assert f.alpha.len == 16
	mut worst := 0.0
	for row in f.alpha {
		al := fluid_named(row.fluid).alpha(row.tr, row.vr)
		got := [al.a, al.a_t, al.a_v, al.a_tt, al.a_tv, al.a_vv]
		for k in 0 .. 6 {
			e := rel(got[k], row.alpha[k])
			worst = math.max(worst, e)
			assert e <= 1e-13, '${row.fluid} at (${row.tr}, ${row.vr}) term ${k}: ${got[k]} against ${row.alpha[k]}'
		}
		assert math.abs(row.z - row.z_from_alpha) <= 1e-15
	}
	println('αʳ against mpmath: worst ${worst}')
}

// Each fluid's roots at (Tr, Pr) are its branches' (as in the scan below),
// and g with its derivatives is mpmath's through the root. The walks stop
// at 1e-12 of Vr, or where Pr's rounding has the last word, and Newton's
// last step leaves Vr good to rounding: measured 6.9e-16. g's second
// derivatives divide by ∂Pr/∂Vr, small near a spinodal: measured 5.6e-12
// at worst, against g's 6.7e-13 (both relative to max(1, |value|)), each
// limit a few times its measure.
fn test_fluids_against_mpmath() {
	f := lkp_fixture() or { panic(err) }
	assert f.fluids.len > 80
	mut worst := []f64{len: 7}
	for row in f.fluids {
		k := fluid_named(row.fluid)
		for label in ['liquid', 'vapour'] {
			want := if label == 'liquid' { row.liquid } else { row.vapour }
			root := if label == 'liquid' { thermo.Root.liquid } else { thermo.Root.vapor }
			got := k.at(row.tr, row.pr, root) or {
				assert false, '${row.fluid} at (${row.tr}, ${row.pr}) ${label}: ${err}'
				continue
			}
			errs := [math.abs(got.vr - want.vr) / want.vr, rel(got.z(), want.z), rel(got.g, want.g),
				rel(got.g_t, want.g_t), rel(got.g_p, want.g_p),
				rel(got.g_tt, want.g_tt) + rel(got.g_tp, want.g_tp), rel(got.g_pp, want.g_pp)]
			limits := [1e-14, 1e-13, 3e-12, 1e-13, 1e-13, 2e-11, 1e-11]
			for i, e in errs {
				worst[i] = math.max(worst[i], e)
				assert e <= limits[i], '${row.fluid} at (${row.tr}, ${row.pr}) ${label}, term ${i}: ${e}'
			}
		}
	}
	println('fluids against mpmath (vr, z, g, g_t, g_p, g_tt+g_tp, g_pp): ${worst}')
}

// The volume solvers against a brute-force scan of Pr(Vr) on a grid of
// states over Lee and Kesler's tables' range and beyond. A branch's root is
// the first the scan reaches from its end of Vr with Pr monotonic: at low
// Tr the equation has a loop beyond its vapour spinodal and a spurious root
// past it, which isn't the vapour's. The solvers' liquid is the liquid
// branch's root, or else the vapour's, and their vapour likewise.
fn test_roots_by_scan() {
	mut states := 0
	mut multi := 0
	mut spurious := 0
	mut lower := 0 // of those, with its root's g below the branches'
	for k in [simple_fluid, reference_fluid] {
		for it in 0 .. 38 {
			tr := 0.30 + 0.1 * f64(it) // 0.30 to 4.0
			for ip in 0 .. 25 {
				pr := math.pow(10.0, -2.0 + f64(ip) / 8.0) // 0.01 to 13.3
				s := scan_roots(k, tr, pr)
				assert s.roots.len > 0, '${k.name} at (${tr}, ${pr}): no root by the scan'
				states++
				if s.roots.len > 1 {
					multi++
				}
				for v in s.roots {
					if v != s.liquid && v != s.vapour && k.pr_slope(tr, v).slope < 0.0 {
						spurious++ // mechanically stable, on neither branch
						g := k.point(tr, pr, v).g
						if [s.liquid, s.vapour].all(it == 0.0 || k.point(tr, pr, it).g >= g) {
							lower++
						}
						break
					}
				}
				want_l := if s.liquid > 0.0 { s.liquid } else { s.vapour }
				want_v := if s.vapour > 0.0 { s.vapour } else { s.liquid }
				assert want_l > 0.0, '${k.name} at (${tr}, ${pr}): no branch reaches it, roots ${s.roots}'
				// A branch the scan finds no root on, its walk finds none.
				if s.liquid == 0.0 {
					assert k.liquid_vr(tr, pr) == none, '${k.name} at (${tr}, ${pr}): a liquid root ${k.liquid_vr(tr, pr)}, scan ${s}'
				}
				if s.vapour == 0.0 {
					assert k.vapour_vr(tr, pr) == none, '${k.name} at (${tr}, ${pr}): a vapour root ${k.vapour_vr(tr, pr)}, scan ${s}'
				}
				liq := k.at(tr, pr, .liquid) or { panic(err) }
				vap := k.at(tr, pr, .vapor) or { panic(err) }
				assert math.abs(liq.vr - want_l) <= 1e-9 * want_l, '${k.name} at (${tr}, ${pr}): liquid ${liq.vr}, scan ${s}'
				assert math.abs(vap.vr - want_v) <= 1e-9 * want_v, '${k.name} at (${tr}, ${pr}): vapour ${vap.vr}, scan ${s}'
			}
		}
	}
	println('roots by scan: ${states} states, ${multi} with more than one root, ${spurious} with a stable root on neither branch, ${lower} of them below the branches in g')
	// The spurious roots are the equation's, so their count is fixed. None
	// is ever lower in g than the branches' roots, so the walks never pass
	// over a stable phase by keeping to their branches.
	assert multi == 169 && spurious == 43
	assert lower == 0
	// A root below vr_min isn't the liquid walk's: Pr at its start is below.
	for k in [simple_fluid, reference_fluid] {
		assert k.liquid_vr(2.0, 1e9) == none
	}
	// Just below Tc the liquid spinodal's Pr is positive, so at low Pr the
	// liquid branch has no root and its walk must stop at the spinodal, not
	// carry on to the vapour's root (or a negative volume).
	mut no_liquid := 0
	mut no_vapour := 0
	for k in [simple_fluid, reference_fluid] {
		for it in 0 .. 30 {
			tr := 0.70 + 0.01 * f64(it) // 0.70 to 0.99
			for ip in 0 .. 30 {
				pr := 0.04 * f64(ip + 1) // 0.04 to 1.2
				s := scan_roots(k, tr, pr)
				if s.liquid == 0.0 {
					no_liquid++
					assert k.liquid_vr(tr, pr) == none, '${k.name} at (${tr}, ${pr}): a liquid root ${k.liquid_vr(tr, pr)}, scan ${s}'
				}
				if s.vapour == 0.0 {
					no_vapour++
					assert k.vapour_vr(tr, pr) == none, '${k.name} at (${tr}, ${pr}): a vapour root ${k.vapour_vr(tr, pr)}, scan ${s}'
				}
			}
		}
	}
	println('near Tc: ${no_liquid} states with no liquid root, ${no_vapour} with no vapour root')
	assert no_liquid > 0 && no_vapour > 0
}

struct Scan {
	roots  []f64
	liquid f64 // the liquid branch's root, or 0
	vapour f64 // the vapour branch's root, or 0
}

// scan_roots is every root of Pr(Vr) = pr on Vr from 0.01 to 1e6, by sign
// changes on 3,000 points in ln Vr, each refined by bisection, and the
// branches' roots (test_roots_by_scan).
fn scan_roots(k Bwr, tr f64, pr f64) Scan {
	f := fn [k, tr, pr] (vr f64) f64 {
		al := k.alpha(tr, vr)
		return tr / vr - tr * al.a_v - pr
	}
	grid := []f64{len: 3001, init: 0.01 * math.pow(10.0, 8.0 * f64(index) / 3000.0)}
	vals := grid.map(f(it))
	mut out := []f64{}
	for i in 1 .. grid.len {
		if (vals[i - 1] < 0.0) != (vals[i] < 0.0) {
			mut lo, mut hi := grid[i - 1], grid[i]
			mut flo := vals[i - 1]
			for _ in 0 .. 200 {
				mid := 0.5 * (lo + hi)
				fm := f(mid)
				if (fm < 0.0) == (flo < 0.0) {
					lo, flo = mid, fm
				} else {
					hi = mid
				}
				if hi - lo <= 1e-15 * hi {
					break
				}
			}
			out << 0.5 * (lo + hi)
		}
	}
	mut liquid, mut vapour := 0.0, 0.0
	for i in 1 .. grid.len {
		if (vals[i - 1] < 0.0) != (vals[i] < 0.0) {
			liquid = out[0]
			break
		}
		if vals[i] > vals[i - 1] {
			break
		}
	}
	for i := grid.len - 1; i > 0; i-- {
		if (vals[i - 1] < 0.0) != (vals[i] < 0.0) {
			vapour = out.last()
			break
		}
		if vals[i - 1] < vals[i] {
			break
		}
	}
	return Scan{out, liquid, vapour}
}

fn mixture_of(row MixRow) !Lkp {
	mut comps := []thermo.Component{}
	for i, name in row.compounds {
		comps << thermo.Component{
			name:  name
			tc:    row.tc[i]
			pc:    row.pc[i]
			omega: row.omega[i]
			mw:    0.016
		}
	}
	mut pairs := []LkpPair{}
	for kr in row.kij {
		pairs << LkpPair{
			i: row.compounds.index(kr.a)
			j: row.compounds.index(kr.b)
			k: param(kr.k, expr.Definitions{}, quantity.Dim{}, 'kij')!
		}
	}
	return lkp(comps, pairs)!
}

fn root_of(label string) thermo.Root {
	return if label == 'liquid' { thermo.Root.liquid } else { thermo.Root.vapor }
}

// Plöcker's mixtures against mpmath's differentiation of n·g: the
// pseudo-critical point, Z, ln φ, Hʳ, Sʳ, Cpʳ and ln φ's derivatives,
// a T-dependent kᵢⱼ among them (D9). Measured: 1.9e-15 at worst for Z, ln φ,
// Hʳ, Sʳ and Cpʳ, 1.4e-14 for the derivatives (dn's N·∂ln φ/∂n sums terms
// of order 10 that cancel).
fn test_mixtures_against_mpmath() {
	f := lkp_fixture() or { panic(err) }
	assert f.mixtures.len == 10
	mut worst := []f64{len: 8}
	for row in f.mixtures {
		m := mixture_of(row) or { panic(err) }
		what := '${row.mixture} at ${row.t} K, ${row.p} Pa, ${row.label}'
		ps := m.pseudo(row.t, row.n) or { panic(err) }
		assert rel(ps.tc, row.tc_m) <= 1e-14 && rel(ps.pc, row.pc_m) <= 1e-14 && rel(ps.omega, row.omega_m) <= 1e-15, what
		st := m.phase(row.t, row.p, row.n, root_of(row.label)) or { panic(err) }
		pr := m.phase_residual(st)
		d := m.ln_phi_derivs(st) or { panic(err) }
		nt := numeric.sum(row.n)
		rt := thermo.r_gas * row.t
		mut errs := [rel(st.z, row.z), 0.0, rel(pr.h / (nt * rt), row.h / (nt * rt)),
			rel(pr.s / (nt * thermo.r_gas), row.s / (nt * thermo.r_gas)),
			rel(pr.cp / (nt * thermo.r_gas), row.cp / (nt * thermo.r_gas)), 0.0, 0.0, 0.0]
		for i in 0 .. row.n.len {
			errs[1] = math.max(errs[1], rel(st.ln_phi[i], row.ln_phi[i]))
			errs[5] = math.max(errs[5], rel(d.dt[i] * row.t, row.dt[i] * row.t))
			errs[6] = math.max(errs[6], rel(d.dp[i] * row.p, row.dp[i] * row.p))
			for j in 0 .. row.n.len {
				errs[7] = math.max(errs[7], rel(d.dn[i * row.n.len + j], row.dn[i * row.n.len + j]))
			}
		}
		limits := [1e-14, 1e-14, 1e-14, 1e-14, 1e-14, 1e-13, 1e-13, 1e-13]
		for i, e in errs {
			worst[i] = math.max(worst[i], e)
			assert e <= limits[i], '${what}, term ${i}: ${e}'
		}
	}
	println('mixtures against mpmath (z, ln φ, h, s, cp, dt, dp, dn): ${worst}')
}

// ln φ's derivatives are those of the phase's own ln φ by central
// differences, the composition's are symmetric, Gibbs–Duhem holds, and
// Σ xᵢ ln φᵢ is Gʳ/RT.
fn test_derivatives_and_identities() {
	f := lkp_fixture() or { panic(err) }
	for row in f.mixtures {
		m := mixture_of(row) or { panic(err) }
		root := root_of(row.label)
		st := m.phase(row.t, row.p, row.n, root) or { panic(err) }
		d := m.ln_phi_derivs(st) or { panic(err) }
		nc := row.n.len
		nt := numeric.sum(row.n)
		ht := 1e-5 * row.t
		hp := 1e-5 * row.p
		up := m.phase(row.t + ht, row.p, row.n, root) or { panic(err) }
		dn := m.phase(row.t - ht, row.p, row.n, root) or { panic(err) }
		pu := m.phase(row.t, row.p + hp, row.n, root) or { panic(err) }
		pd := m.phase(row.t, row.p - hp, row.n, root) or { panic(err) }
		mut gd := []f64{len: nc}
		for i in 0 .. nc {
			ct := (up.ln_phi[i] - dn.ln_phi[i]) / (2.0 * ht)
			cpd := (pu.ln_phi[i] - pd.ln_phi[i]) / (2.0 * hp)
			assert math.abs(ct - d.dt[i]) * row.t <= 1e-6 * math.max(1.0, math.abs(d.dt[i] * row.t))
			assert math.abs(cpd - d.dp[i]) * row.p <= 1e-6 * math.max(1.0, math.abs(d.dp[i] * row.p))
			for j in 0 .. nc {
				assert math.abs(d.dn[i * nc + j] - d.dn[j * nc + i]) <= 1e-11 * math.max(1.0,
					math.abs(d.dn[i * nc + j]))
				gd[j] += row.n[i] / nt * d.dn[i * nc + j]
			}
		}
		for j in 0 .. nc {
			assert math.abs(gd[j]) <= 1e-11, '${row.mixture}: Gibbs–Duhem ${gd}'
		}
		q := m.of(st) or { panic(err) }
		mut sum := 0.0
		for i in 0 .. nc {
			sum += row.n[i] / nt * st.ln_phi[i]
		}
		assert math.abs(sum - q.g) <= 1e-13 * math.max(1.0, math.abs(q.g))
		pr := m.phase_residual(st)
		// Hʳ = −RT²·Σ nᵢ ∂ln φᵢ/∂T, and (∂V/∂P)'s reciprocal is RT·Σ ∂ln φ/∂P's.
		mut sdt := 0.0
		mut sdp := 0.0
		for i in 0 .. nc {
			sdt += row.n[i] * d.dt[i]
			sdp += row.n[i] * d.dp[i]
		}
		assert math.abs(pr.h + thermo.r_gas * row.t * row.t * sdt) <= 1e-11 * math.max(1.0, math.abs(pr.h))
		assert math.abs(st.v - nt * thermo.r_gas * row.t / row.p - thermo.r_gas * row.t * sdp) <= 1e-11 * st.v
		// (∂V/∂P)_T and (∂V/∂T)_P against central differences of V, and
		// Cvʳ = (∂Uʳ/∂T)_V, Uʳ = Hʳ − PV + NRT, by a difference at fixed V:
		// each state's P found again by Newton on V. Differences of 1e-5 of
		// the variable leave about 1e-9 of truncation and rounding.
		dvdp := (pu.v - pd.v) / (2.0 * hp)
		dvdt := (up.v - dn.v) / (2.0 * ht)
		assert math.abs(dvdp * pr.dp_dv - 1.0) <= 1e-7, '${row.mixture}: ∂V/∂P ${dvdp} against ${1.0 / pr.dp_dv}'
		assert math.abs(dvdt - pr.dv_dt) <= 1e-7 * math.abs(pr.dv_dt)
		mut ur := []f64{len: 2}
		for side in 0 .. 2 {
			ts := row.t + if side == 0 { ht } else { -ht }
			mut ps := row.p
			mut s2 := st
			for _ in 0 .. 30 {
				s2 = m.phase(ts, ps, row.n, root) or { panic(err) }
				r2 := m.phase_residual(s2)
				dp := (s2.v - st.v) * r2.dp_dv
				ps -= dp
				if math.abs(dp) <= 1e-13 * ps {
					break
				}
			}
			s2 = m.phase(ts, ps, row.n, root) or { panic(err) }
			ur[side] = m.phase_residual(s2).h - ps * s2.v + nt * thermo.r_gas * ts
		}
		cv := (ur[0] - ur[1]) / (2.0 * ht)
		assert math.abs(cv - pr.cv) <= 1e-6 * math.max(nt * thermo.r_gas, math.abs(pr.cv)), '${row.mixture}: Cvʳ ${pr.cv} against ${cv}'
	}
}

// The stable phase is whichever of the two has the lower Gʳ, and the label
// of each is the branch it's on.
fn test_stable_and_labels() {
	// n-butane at 350 K and 9 bar, just below its vapour pressure (9.4 bar):
	// a liquid and a vapour, the vapour stable.
	m := lkp([thermo.Component{'n-butane', 425.12, 3.796e6, 0.199, 0.058}], []) or { panic(err) }
	t, p, n := 350.0, 9e5, [1.0]
	liq := m.phase(t, p, n, .liquid) or { panic(err) }
	vap := m.phase(t, p, n, .vapor) or { panic(err) }
	st := m.phase(t, p, n, .stable) or { panic(err) }
	assert liq.v < vap.v
	assert m.phase_label(liq) == .liquid
	assert m.phase_label(vap) == .vapor
	gl := m.of(liq) or { panic(err) }
	gv := m.of(vap) or { panic(err) }
	assert st.v == if gl.g < gv.g { liq.v } else { vap.v }
	assert st.v == vap.v
	// A dense supercritical phase is liquid, a dilute one vapour.
	sc := lkp([thermo.Component{'methane', 190.56, 4.599e6, 0.011, 0.016}], []) or { panic(err) }
	dense := sc.phase(250.0, 5e7, [1.0], .stable) or { panic(err) }
	thin := sc.phase(250.0, 1e6, [1.0], .stable) or { panic(err) }
	assert sc.phase_label(dense) == .liquid
	assert sc.phase_label(thin) == .vapor
	// At Tr = 1.5 and Pr = 3 methane is one phase with Vr,m between Plöcker's
	// critical Z and twice it: vapour, by the critical density.
	mid := sc.phase(1.5 * 190.56, 3.0 * 4.599e6, [1.0], .stable) or { panic(err) }
	q := sc.of(mid) or { panic(err) }
	vr := (1.0 + q.gx[1]) * q.tr / q.pr
	assert vr > q.ps.zc && vr < 2.0 * q.ps.zc
	assert sc.phase_label(mid) == .vapor
}

// Below Tr = 0.3 there's no state, said with why; a kᵢⱼ that isn't
// positive at T is refused, as are compositions and constants that aren't
// physical.
fn test_refusals() {
	c := [thermo.Component{'methane', 190.56, 4.599e6, 0.011, 0.016},
		thermo.Component{'n-decane', 617.7, 2.11e6, 0.491, 0.142}]
	m := lkp(c, []) or { panic(err) }
	m.phase(150.0, 1e5, [0.0, 1.0], .liquid) or {
		assert err.msg().contains('Tr = T/Tc,m is')
		assert err is ModelError
	}
	if _ := m.phase(150.0, 1e5, [0.0, 1.0], .liquid) {
		assert false
	}
	assert m.no_state(50.0, 1e5)
	assert m.no_state(0.299 * 190.56, 1e5)
	assert !m.no_state(0.301 * 190.56, 1e5)
	assert !m.no_state(100.0, 1e5)
	if _ := m.phase(400.0, 1e5, [1.0], .liquid) {
		assert false
	}
	if _ := m.phase(400.0, 1e5, [-1.0, 2.0], .liquid) {
		assert false
	}
	if _ := m.phase(400.0, -1.0, [1.0, 1.0], .liquid) {
		assert false
	}
	// kᵢⱼ = −0.12 at 400 K: small enough that the pseudo-critical point is
	// still finite, so only the sign refuses it.
	bad := lkp(c, [LkpPair{0, 1, param('1 - 0.0028*(T in K)', expr.Definitions{}, quantity.Dim{},
		'kij') or { panic(err) }}]) or { panic(err) }
	bad.phase(400.0, 1e5, [0.5, 0.5], .vapor) or { assert err.msg().contains('must be positive') }
	if _ := bad.phase(400.0, 1e5, [0.5, 0.5], .vapor) {
		assert false
	}
	if _ := lkp(c, [LkpPair{0, 0, constant(1.1)}]) {
		assert false
	}
	if _ := lkp([thermo.Component{'x', 300.0, 0.0, 0.1, 0.1}], []) {
		assert false
	}
	if _ := lkp([thermo.Component{'x', 300.0, 4e6, 4.0, 0.1}], []) {
		assert false
	}
}

// A pure fluid's pseudo-critical point is its own: v_c,m = v_c and
// T_c,m = Tc, so Pc,m = Pc whatever the kᵢⱼ.
fn test_pure_pseudo_critical() {
	c := [thermo.Component{'methane', 190.56, 4.599e6, 0.011, 0.016},
		thermo.Component{'n-decane', 617.7, 2.11e6, 0.491, 0.142}]
	m := lkp(c, [LkpPair{0, 1, constant(1.533)}]) or { panic(err) }
	for i in 0 .. 2 {
		mut n := [0.0, 0.0]
		n[i] = 2.0
		ps := m.pseudo(300.0, n) or { panic(err) }
		assert math.abs(ps.tc - c[i].tc) <= 1e-13 * c[i].tc
		assert math.abs(ps.pc - c[i].pc) <= 1e-13 * c[i].pc
		assert ps.omega == c[i].omega
	}
}

struct TableCell {
	tr      f64
	pr      f64
	printed string
	phase   string
}

struct LkTable {
	table    int
	quantity string
	fluid    string
	decimals int
	cells    []TableCell
}

struct LkTables {
	omega_r f64
	tables  []LkTable
}

// table_value is a table's quantity from a fluid's g at reduced (Tr, Pr):
// z; h = (H° − H)/RTc = Tr²·∂g/∂Tr; s = (S° − S)/R = Tr·∂g/∂Tr + g (S° the
// ideal gas at T and P); f = log₁₀(f/P); cp = (Cp − Cp°)/R.
fn table_value(q string, f FluidPoint, tr f64) f64 {
	return match q {
		'z' { f.z() }
		'h' { tr * tr * f.g_t }
		's' { tr * f.g_t + f.g }
		'f' { f.g / math.ln10 }
		else { -(2.0 * tr * f.g_t + tr * tr * f.g_tt) }
	}
}

// Lee and Kesler's Tables 5 to 14 as printed, ten rows of Tr, every Pr
// (testdata/m12_lk_tables.json, tools/gen_m12_lk_tables.py), each cell on
// the branch whose value it is. The equations give the printed digits to
// rounding (0.57 units of the last digit at worst) in Tables 5, 6, 7 and 9,
// and in 11 but for one cell (0.87). The others part from the equations in
// two places, the same in the generator's own model:
// - the deviation tables of H, S and log f at Tr = 0.3 and 0.5 below
//   Pr = 5 (up to 19 units in Table 10), though Z's (Table 6) agrees
//   there, so it's the printed reference fluid's g, not its volume, that
//   differs: Lee and Kesler join their equation to others' low-T
//   correlations there ("a smooth transition", their p. 510);
// - the Cp tables in the liquid and near the critical point (up to 60
//   units in Table 14 at Tr = 0.3, 11 at Tr = 0.7), scattered as a
//   difference quotient's noise would be.
// From Tr = 0.7 up, every cell of Tables 5 to 12 is within 1.5 units. Each
// table's worst and its count of cells past 0.6 units are numbers that
// can't grow.
fn test_lee_kesler_tables() {
	data := json2.decode[LkTables](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm12_lk_tables.json'))!)!
	assert data.omega_r == omega_r
	// table: (worst in units of the last digit, cells past 0.6 units)
	limits := {
		5:  [0.6, 0.0]
		6:  [0.6, 0.0]
		7:  [0.6, 0.0]
		8:  [8.7, 33.0]
		9:  [0.6, 0.0]
		10: [19.4, 28.0]
		11: [0.9, 1.0]
		12: [3.4, 15.0]
		13: [4.7, 34.0]
		14: [59.8, 57.0]
	}
	mut counts := map[int]int{}
	mut mismatched := 0 // simple-fluid cells whose branch isn't the stable phase
	for t in data.tables {
		unit := math.pow(10.0, -f64(t.decimals))
		mut worst := 0.0
		mut past := 0
		for c in t.cells {
			root := match c.phase {
				'liquid' { thermo.Root.liquid }
				'vapour' { thermo.Root.vapor }
				else { thermo.Root.stable }
			}
			s := simple_fluid.at(c.tr, c.pr, root)!
			mut v := table_value(t.quantity, s, c.tr)
			if t.fluid == 'deviation' {
				r := reference_fluid.at(c.tr, c.pr, root)!
				v = (table_value(t.quantity, r, c.tr) - v) / omega_r
			} else if c.phase != 'either' {
				st := simple_fluid.at(c.tr, c.pr, .stable)!
				if st.vr != s.vr {
					mismatched++
				}
			}
			e := math.abs(v - c.printed.f64()) / unit
			assert e <= limits[t.table][0], 'Table ${t.table} at (${c.tr}, ${c.pr}): ${v} against ${c.printed}'
			if t.table <= 12 && c.tr >= 0.7 {
				assert e <= 1.5, 'Table ${t.table} at (${c.tr}, ${c.pr}): ${v} against ${c.printed}'
			}
			worst = math.max(worst, e)
			if e > 0.6 {
				past++
			}
		}
		println('Table ${t.table}: ${t.cells.len} cells, worst ${worst:.2f} units, ${past} past 0.6')
		counts[t.table] = past
	}
	for k, v in counts {
		assert f64(v) <= limits[k][1], 'Table ${k}: ${v} cells past 0.6 units'
	}
	// The tables' liquid–vapour boundary isn't quite the equation's: five
	// simple-fluid cells beside it print the branch of higher g.
	println('simple-fluid cells on a branch not its stable phase: ${mismatched}')
	assert mismatched <= 5
}

// A phase keeps both fluids on one branch (fluid_roots). Methane–propane–
// n-decane at 400 K and 5 bar, 85% decane (the flash test's trial): the
// reference fluid has no vapour root there, and the vapour took its liquid
// root beside the simple fluid's vapour, which ω_m/ω_r = 1.23 extrapolated
// to Z = −0.03, a negative volume the stable phase chose. Now that vapour
// is both fluids' liquid, the model's only phase, the same as its liquid.
// And on a grid of compositions, T and P, every phase LKP gives has Z > 0,
// and its two fluids on one branch wherever both have one.
fn test_one_branch() {
	comps := [thermo.Component{'methane', 190.56, 4.599e6, 0.0115, 0.016},
		thermo.Component{'propane', 369.83, 4.248e6, 0.1523, 0.044},
		thermo.Component{'n-decane', 617.7, 2.11e6, 0.4923, 0.142}]
	m := lkp(comps, []) or { panic(err) }
	w := [0.05, 0.1, 0.85]
	liq := m.phase(400.0, 5e5, w, .liquid) or { panic(err) }
	vap := m.phase(400.0, 5e5, w, .vapor) or { panic(err) }
	st := m.phase(400.0, 5e5, w, .stable) or { panic(err) }
	assert vap.v > 0.0 && st.v > 0.0
	assert vap.v == liq.v && st.v == liq.v
	assert m.phase_label(st) == .liquid
	mut phases := 0
	mut mixed := 0
	for a in 0 .. 11 {
		for b in 0 .. 11 - a {
			x := [f64(a) / 10.0, f64(b) / 10.0, f64(10 - a - b) / 10.0].map(math.max(it, 1e-6))
			for t in [250.0, 300.0, 400.0, 500.0, 600.0] {
				for p in [1e4, 1e5, 5e5, 2e6, 1e7] {
					for root in [thermo.Root.liquid, .vapor, .stable] {
						q := m.at(t, p, x, root) or { continue }
						phases++
						assert 1.0 + q.gx[1] > 0.0, '${x} at ${t} K, ${p} Pa: Z ${1.0 + q.gx[1]}'
						l0 := simple_fluid.liquid_vr(q.tr, q.pr)
						v0 := simple_fluid.vapour_vr(q.tr, q.pr)
						lr := reference_fluid.liquid_vr(q.tr, q.pr)
						vr := reference_fluid.vapour_vr(q.tr, q.pr)
						on_l := l0 != none && lr != none && q.simple.vr == l0 or { 0.0 }
							&& q.ref.vr == lr or { 0.0 }
						on_v := v0 != none && vr != none && q.simple.vr == v0 or { 0.0 }
							&& q.ref.vr == vr or { 0.0 }
						common := (l0 != none && lr != none) || (v0 != none && vr != none)
						if common {
							assert on_l || on_v, '${x} at ${t} K, ${p} Pa, ${root}: the fluids on two branches'
						} else {
							mixed++
						}
					}
				}
			}
		}
	}
	println('LKP phases on one branch: ${phases}, ${mixed} where no branch holds both fluids')
	assert phases > 1000
}

// ω_m/ω_r above 1 extrapolates past the reference fluid: at ω = 3 (7.5
// times ω_r) a cold liquid's Z goes below zero, and the model refuses it
// rather than give a negative volume. The vapour at low Pr stays positive.
fn test_negative_z_refused() {
	m := lkp([thermo.Component{'heavy', 600.0, 1e6, 3.0, 0.5}], []) or { panic(err) }
	if q := m.at(0.35 * 600.0, 1e6, [1.0], .liquid) {
		assert false, 'a liquid with Z = ${1.0 + q.gx[1]}'
	} else {
		assert err.msg().contains('no phase'), err.msg()
	}
	q := m.at(0.9 * 600.0, 1e3, [1.0], .vapor) or { panic(err) }
	assert 1.0 + q.gx[1] > 0.0
}
