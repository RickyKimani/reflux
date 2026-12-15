// Envelopes and saturation lines (M12 step 10, criterion 8): every point
// checked from scratch, each envelope's critical point against Heidemann
// and Khalil's (critical_points), its cricondenbar and cricondentherm
// against flash's vapour-fraction flashes either side, quality lines
// meeting at the critical point, and a pure fluid's line to its critical
// point with Psat at Tc(1 − 1e-6) and at 10 K (M10a's carried item).
import components
import envelope
import eos
import flash
import math
import numeric
import thermo

fn comps_of(names []string) ![]thermo.Component {
	db := components.open(components.data_root(), [])!
	mut out := []thermo.Component{}
	for n in names {
		out << db.find(n)!.component()!
	}
	return out
}

fn pr(names []string) !thermo.Cubic {
	return thermo.new_cubic(.pr, comps_of(names)!)!
}

const natural_gas = ['methane', 'ethane', 'propane', 'n-butane', 'n-pentane', 'nitrogen',
	'carbon dioxide']
const natural_gas_z = [0.85, 0.06, 0.03, 0.02, 0.01, 0.02, 0.01]

// check holds an envelope's every point from scratch: each phase solved
// at (T, P) by the model, ln(xᵢφᵢ) equal across them; the feed one of the
// two (β = 1) or between them by the lever rule; and a stability test of
// the feed finding no other phase at a point not marked metastable. It
// returns the worst fugacity gap and the metastable points.
fn check(m thermo.PhaseModel, e envelope.Envelope) !(f64, int) {
	nc := e.z.len
	mut worst := 0.0
	mut meta := 0
	for p in e.points {
		sl := m.phase(p.t, p.p, p.liquid, .liquid)!
		sv := m.phase(p.t, p.p, p.vapour, .vapor)!
		for i in 0 .. nc {
			gap := math.abs(math.log(p.liquid[i]) + sl.ln_phi[i] - math.log(p.vapour[i]) - sv.ln_phi[i])
			worst = math.max(worst, gap)
		}
		mut sx, mut sy := 0.0, 0.0
		for i in 0 .. nc {
			sx += p.liquid[i]
			sy += p.vapour[i]
		}
		assert math.abs(sx - 1.0) <= 1e-12 && math.abs(sy - 1.0) <= 1e-12
		if e.beta == 1.0 {
			// the feed is the vapour before the critical point and the
			// liquid after: the other phase is incipient, of no amount
			mut dv, mut dl := 0.0, 0.0
			for i in 0 .. nc {
				dv = math.max(dv, math.abs(p.vapour[i] - e.z[i]))
				dl = math.max(dl, math.abs(p.liquid[i] - e.z[i]))
			}
			assert math.min(dv, dl) <= 1e-14
		} else {
			for i in 0 .. nc {
				a := (1.0 - e.beta) * p.liquid[i] + e.beta * p.vapour[i]
				b := (1.0 - e.beta) * p.vapour[i] + e.beta * p.liquid[i]
				// Σ(y − x) is zero to the corrector's tolerance, 1e-11, so Σx
				// and Σy are one to that before they're normalised
				assert math.min(math.abs(a - e.z[i]), math.abs(b - e.z[i])) <= 1e-11
			}
		}
		if p.metastable {
			// the claim: a stability test of the feed finds another phase
			meta++
			st := flash.stability(m, p.t, p.p, e.z)!
			assert !st.stable
			inc := st.incipient() or { panic('no incipient phase') }
			assert inc.tm < -1e-8
		} else {
			st := flash.stability(m, p.t, p.p, e.z)!
			if !st.stable {
				inc := st.incipient() or { continue }
				assert inc.tm >= -1e-8, 'at ${p.t} K, ${p.p} Pa: ${inc.tm}'
			}
		}
	}
	return worst, meta
}

fn feed_is_vapour(e envelope.Envelope, p envelope.EnvelopePoint) bool {
	mut dv := 0.0
	for i in 0 .. e.z.len {
		dv = math.max(dv, math.abs(p.vapour[i] - e.z[i]))
	}
	return dv <= 1e-14
}

// Equations are the line's equations rebuilt from the model alone, at a
// point's phases: the phase of fraction β (y) and the other (x) on the
// roots the point gives them, unknowns [ln Kᵢ, ln T, ln P], Kᵢ = yᵢ/xᵢ.
struct Equations {
	m      thermo.PhaseModel
	z      []f64
	beta   f64
	root_x thermo.Root
	root_y thermo.Root
}

fn (q Equations) g(v []f64) ![]f64 {
	nc := q.z.len
	t, p := math.exp(v[nc]), math.exp(v[nc + 1])
	mut x := []f64{len: nc}
	mut y := []f64{len: nc}
	for i in 0 .. nc {
		k := math.exp(v[i])
		x[i] = q.z[i] / (1.0 - q.beta + q.beta * k)
		y[i] = k * x[i]
	}
	sx := q.m.phase(t, p, x, q.root_x)!
	sy := q.m.phase(t, p, y, q.root_y)!
	mut out := []f64{len: nc + 1}
	for i in 0 .. nc {
		out[i] = v[i] + sy.ln_phi[i] - sx.ln_phi[i]
		out[nc] += y[i] - x[i]
	}
	return out
}

fn central(q Equations, v []f64, j int, h f64) ![]f64 {
	mut vp := v.clone()
	mut vm := v.clone()
	vp[j] += h
	vm[j] -= h
	gp := q.g(vp)!
	gm := q.g(vm)!
	return []f64{len: gp.len, init: (gp[index] - gm[index]) / (2.0 * h)}
}

// slope is a line's d ln P/d ln T at a point (k = nc + 1), or its
// d ln T/d ln P (k = nc), from scratch: the line's tangent from the
// equations' Jacobian by central differences at h = 1e-4 and h/2 with
// Richardson's extrapolation (near the critical point the equations grow
// ill-conditioned: 1e-6 alone is 7e-8 off there, this 2e-9), zero at an
// extremum.
fn slope(m thermo.PhaseModel, e envelope.Envelope, pt envelope.EnvelopePoint, k int) !f64 {
	h := 1e-4
	nc := e.z.len
	// which phase has fraction β
	mut lever := 0.0
	for i in 0 .. nc {
		lever = math.max(lever, math.abs((1.0 - e.beta) * pt.liquid[i] + e.beta * pt.vapour[i] - e.z[i]))
	}
	y_is_vapour := lever <= 1e-12
	ys := if y_is_vapour { pt.vapour } else { pt.liquid }
	xs := if y_is_vapour { pt.liquid } else { pt.vapour }
	q := Equations{
		m:      m
		z:      e.z
		beta:   e.beta
		root_x: if y_is_vapour { thermo.Root.liquid } else { thermo.Root.vapor }
		root_y: if y_is_vapour { thermo.Root.vapor } else { thermo.Root.liquid }
	}
	mut v := []f64{len: nc + 2}
	for i in 0 .. nc {
		v[i] = math.log(ys[i] / xs[i])
	}
	v[nc] = math.log(pt.t)
	v[nc + 1] = math.log(pt.p)
	mut jac := [][]f64{len: nc + 2}
	for j in 0 .. nc + 2 {
		d1 := central(q, v, j, h)!
		d2 := central(q, v, j, 0.5 * h)!
		jac[j] = []f64{len: nc + 1, init: (4.0 * d2[index] - d1[index]) / 3.0}
	}
	// the other of ln T and ln P's tangent held at one: solve for the rest
	other := if k == nc { nc + 1 } else { nc }
	mut cols := []int{}
	for j in 0 .. nc + 2 {
		if j != other {
			cols << j
		}
	}
	mut a := []f64{len: (nc + 1) * (nc + 1)}
	mut b := []f64{len: nc + 1}
	for r in 0 .. nc + 1 {
		for c, j in cols {
			a[r * (nc + 1) + c] = jac[j][r]
		}
		b[r] = -jac[other][r]
	}
	sol := numeric.lu_factor(a, nc + 1)!.solve(b)!
	for c, j in cols {
		if j == k {
			return sol[c]
		}
	}
	return error('no such variable')
}

// vertex_offset is how far, in the other of ln T and ln P, a point claimed
// to be the line's extremum in k lies from it: the slope there over the
// slope's own slope, taken between the line's points either side.
fn vertex_offset(m thermo.PhaseModel, e envelope.Envelope, pt envelope.EnvelopePoint, k int) !f64 {
	nc := e.z.len
	other := if k == nc { nc + 1 } else { nc }
	mut i := 1
	for i < e.points.len {
		a, b := e.points[i - 1].tangent[k], e.points[i].tangent[k]
		if (a > 0.0) != (b > 0.0) && math.abs(log_of(e.points[i], other) - log_of(pt, other)) < 0.1 {
			break
		}
		i++
	}
	assert i < e.points.len
	a, b := e.points[i - 1], e.points[i]
	curvature := (slope(m, e, b, k)! - slope(m, e, a, k)!) / (log_of(b, other) - log_of(a, other))
	return slope(m, e, pt, k)! / curvature
}

fn log_of(p envelope.EnvelopePoint, k int) f64 {
	return if k == p.liquid.len { math.log(p.t) } else { math.log(p.p) }
}

fn test_methane_ethane_on_pr() {
	m := pr(['methane', 'ethane'])!
	pm := thermo.by_roots(m)
	e := envelope.envelope(pm, [0.5, 0.5])!
	assert e.complete, e.ended
	gap, meta := check(pm, e)!
	assert gap <= 1e-10, '${gap}'
	assert meta == 0
	// one critical point, Heidemann and Khalil's
	assert e.criticals.len == 1
	hk := envelope.critical_points(m, [0.5, 0.5])!
	assert hk.len == 1
	// the crossing by its interpolation, crossing's comment: 1.2e-9 in P
	assert math.abs(e.criticals[0].t / hk[0].t - 1.0) <= 5e-9, '${e.criticals[0].t} ${hk[0].t}'
	assert math.abs(e.criticals[0].p / hk[0].p - 1.0) <= 5e-9, '${e.criticals[0].p} ${hk[0].p}'
	// the cricondenbar and cricondentherm: each the line's extremum from
	// scratch, to 1e-9 of its T (P), and every point below (left of) it
	nc := 2
	cb := e.cricondenbar or { panic('no cricondenbar') }
	ob := vertex_offset(pm, e, cb, nc + 1)!
	assert math.abs(ob) <= 1e-9, '${ob}'
	for p in e.points {
		assert p.p <= cb.p
	}
	ct := e.cricondentherm or { panic('no cricondentherm') }
	ot := vertex_offset(pm, e, ct, nc)!
	assert math.abs(ot) <= 1e-9, '${ot}'
	for p in e.points {
		assert p.t <= ct.t
	}
	// a point of the line that isn't an extremum fails the check
	assert math.abs(slope(pm, e, e.points[10], nc + 1)!) > 0.1
	// the cricondenbar is the bubble side's here, the cricondentherm the
	// dew side's
	assert !feed_is_vapour(e, cb) && feed_is_vapour(e, ct)
	// the line's points, numbers that can't grow
	assert e.points.len <= 56, '${e.points.len}'
}

fn test_quality_lines_meet_at_the_critical_point() {
	m := pr(['methane', 'ethane'])!
	pm := thermo.by_roots(m)
	hk := envelope.critical_points(m, [0.5, 0.5])!
	for beta in [0.0, 0.25, 0.5, 0.75] {
		e := envelope.envelope(pm, [0.5, 0.5], beta: beta)!
		gap, _ := check(pm, e)!
		assert gap <= 1e-10, '${beta}: ${gap}'
		assert e.criticals.len == 1, '${beta}: ${e.criticals.len}'
		assert math.abs(e.criticals[0].t / hk[0].t - 1.0) <= 1e-8, '${beta}: ${e.criticals[0].t}'
		assert math.abs(e.criticals[0].p / hk[0].p - 1.0) <= 1e-8, '${beta}: ${e.criticals[0].p}'
	}
}

fn nearest(cs []envelope.Critical, x envelope.Crossing) envelope.Critical {
	mut near := cs[0]
	for c in cs {
		if math.abs(c.t - x.t) < math.abs(near.t - x.t) {
			near = c
		}
	}
	return near
}

fn test_a_natural_gas_on_pr() {
	m := pr(natural_gas)!
	pm := thermo.by_roots(m)
	e := envelope.envelope(pm, natural_gas_z)!
	assert e.complete, e.ended
	gap, meta := check(pm, e)!
	assert gap <= 1e-10, '${gap}'
	hk := envelope.critical_points(m, natural_gas_z)!
	assert e.criticals.len == 1 && hk.len >= 1
	near := nearest(hk, e.criticals[0])
	// seven components: the crossing's points are worse conditioned, so
	// it's 1.2e-8 from Heidemann and Khalil's in T, 2.5e-8 in P
	assert math.abs(e.criticals[0].t / near.t - 1.0) <= 5e-8, '${e.criticals[0].t} ${near.t}'
	assert math.abs(e.criticals[0].p / near.p - 1.0) <= 5e-8, '${e.criticals[0].p} ${near.p}'
	// a gas condensate: its cricondentherm above its critical point's T
	ct := e.cricondentherm or { panic('no cricondentherm') }
	assert ct.t > near.t
	// numbers that can't grow
	assert e.points.len <= 184 && meta == 0, '${e.points.len} points, ${meta} metastable'
}

fn test_metastable_points() {
	// CO₂–n-hexadecane on PR with its bank's kᵢⱼ: the dew line of 90% CO₂
	// passes through a liquid–liquid region, its points there marked
	db := components.open(components.data_root(), [])!
	f := db.fluid(.pr, ['carbon dioxide', 'n-hexadecane'], components.FluidOptions{})!
	m := f.helmholtz()!
	pm := thermo.by_roots(m)
	e := envelope.envelope(pm, [0.9, 0.1])!
	assert e.complete, e.ended
	gap, meta := check(pm, e)!
	assert gap <= 1e-10, '${gap}'
	assert meta == 19, '${meta}'
	assert e.criticals.len == 1
	// without the tests, none is marked
	plain := envelope.envelope(pm, [0.9, 0.1], stability: false)!
	assert plain.points.len == e.points.len
	assert plain.points.filter(it.metastable).len == 0
}

fn test_lkp_by_its_crossing() {
	// D13 for a PhaseModel: LKP's critical point is where its envelope's K
	// pass through one
	comps := comps_of(['methane', 'ethane'])!
	m := eos.lkp(comps, [])!
	e := envelope.envelope(m, [0.5, 0.5])!
	assert e.complete, e.ended
	gap, _ := check(m, e)!
	assert gap <= 1e-10, '${gap}'
	assert e.criticals.len == 1
	// near PR's, both models on the same constants (1.5% apart in T)
	pr_e := envelope.envelope(thermo.by_roots(pr(['methane', 'ethane'])!), [0.5, 0.5])!
	assert math.abs(e.criticals[0].t / pr_e.criticals[0].t - 1.0) <= 0.02
}

fn test_pcsaft() {
	comps := comps_of(['methane', 'carbon dioxide'])!
	m := eos.pcsaft([
		eos.PcSaftComponent{
			comp:  comps[0]
			m:     1.0
			sigma: 3.7039
			eps:   150.03
		},
		eos.PcSaftComponent{
			comp:  comps[1]
			m:     2.0729
			sigma: 2.7852
			eps:   169.21
		},
	], [], [])!
	pm := thermo.by_roots(m)
	e := envelope.envelope(pm, [0.7, 0.3])!
	assert e.complete, e.ended
	gap, _ := check(pm, e)!
	assert gap <= 1e-10, '${gap}'
	// Heidemann and Khalil's give a second, at 124 K and 2.4 GPa, on the
	// dense liquid's branch: the envelope's is the other
	hk := envelope.critical_points(m, [0.7, 0.3])!
	assert e.criticals.len == 1 && hk.len == 2, '${e.criticals} ${hk}'
	near := nearest(hk, e.criticals[0])
	// 2.1e-9 in P
	assert math.abs(e.criticals[0].t / near.t - 1.0) <= 5e-9, '${e.criticals[0].t} ${near.t}'
	assert math.abs(e.criticals[0].p / near.p - 1.0) <= 5e-9, '${e.criticals[0].p} ${near.p}'
}

// A crossing whose trace has a point within δ of it (M12 step 14): PC-SAFT's
// five-component gas, Gross and Sadowski's parameters, has one 0.0009 past
// it in ln K, from which Newton at −δ ran off to T = 2e-17 K, so it found
// none. From that point's tangent it's 7.1e-9 from Heidemann and Khalil's
// in T, as PR's is (7.3e-9).
fn test_a_crossing_by_a_point_beside_it() {
	db := components.open(components.data_root(), [])!
	names := ['methane', 'ethane', 'propane', 'n-butane', 'n-pentane']
	z0 := [0.8, 0.1, 0.05, 0.03, 0.02]
	// In this order and with methane last: ln K's reference is methane's, so
	// the extrapolation along the tangent is in its kth variable, k 0 or 4.
	for order in [[0, 1, 2, 3, 4], [1, 2, 3, 4, 0]] {
		gas := order.map(db.find(names[it])!.ids.cas)
		z := order.map(z0[it])
		f := db.pcsaft(gas)!.fluid
		m := f.helmholtz()!
		e := envelope.envelope(f.model, z)!
		assert e.complete, e.ended
		hk := envelope.critical_points(m, z)!
		assert e.criticals.len == 1 && hk.len == 1, '${order}: ${e.criticals} ${hk}'
		assert math.abs(e.criticals[0].t / hk[0].t - 1.0) <= 5e-8, '${order}: ${e.criticals[0].t} ${hk[0].t}'
		assert math.abs(e.criticals[0].p / hk[0].p - 1.0) <= 5e-8, '${order}: ${e.criticals[0].p} ${hk[0].p}'
		// The bubble line (M12 step 15): its start's stability test met a
		// trial phase at 113.56 K with no volume root, and refused; that
		// trial is now absent. It crosses the same critical point by its
		// crossing's interpolation from the liquid side, whose corrections at
		// ±δ are worse conditioned than the dew line's: the same path (δ =
		// 0.005) is 4.3e-7 and −5.6e-7 from Heidemann and Khalil's in T on
		// Windows, −7.2e-8 and +1.19e-6 on Linux's libm (CI), 9.5e-7,
		// −1.26e-6, −1.6e-7 and +2.66e-6 in P: noise of either sign. Held at
		// about 2.5 times the worst.
		b := envelope.envelope(f.model, z, beta: 0.0)!
		assert b.complete, b.ended
		assert b.criticals.len == 1, '${order}: ${b.criticals}'
		assert math.abs(b.criticals[0].t / hk[0].t - 1.0) <= 3e-6, '${order}: ${b.criticals[0].t} ${hk[0].t}'
		assert math.abs(b.criticals[0].p / hk[0].p - 1.0) <= 7e-6, '${order}: ${b.criticals[0].p} ${hk[0].p}'
	}
}

fn test_refusals() {
	m := thermo.by_roots(pr(['methane', 'ethane'])!)
	for z, why in {
		'1':      'mole fractions for 2'
		'0.5 0':  'must be positive'
		'0.5 n':  'must be positive'
		'0.5 -1': 'must be positive'
	} {
		zs := z.split(' ').map(if it == 'n' { math.nan() } else { it.f64() })
		if _ := envelope.envelope(m, zs) {
			assert false, '${z}'
		} else {
			assert err is envelope.EnvelopeError
			assert err.msg().contains(why), '${z}: ${err.msg()}'
		}
	}
	for bad in [
		envelope.EnvelopeParams{
			beta: 1.5
		},
		envelope.EnvelopeParams{
			beta: -0.5
		},
		envelope.EnvelopeParams{
			p_start: 0.0
		},
		envelope.EnvelopeParams{
			p_max: 1e4
		},
		envelope.EnvelopeParams{
			t_min: -1.0
		},
		envelope.EnvelopeParams{
			max_points: 0
		},
	] {
		if _ := envelope.envelope(m, [0.5, 0.5], bad) {
			assert false
		} else {
			assert err is envelope.EnvelopeError
			assert err.msg().contains('a vapour fraction of')
				|| err.msg().contains('must be positive, p_max above'), err.msg()
		}
	}
	// a pure fluid's is its saturation line
	one := thermo.by_roots(pr(['methane'])!)
	if _ := envelope.envelope(one, [1.0]) {
		assert false
	} else {
		assert err.msg().contains('saturation line')
	}
	// the trace stops at p_max, not complete
	e := envelope.envelope(m, [0.5, 0.5], p_max: 3e6)!
	assert !e.complete || e.ended.contains('above')
	assert e.ended.contains('P above')
}

// saturated_check holds a saturated pair from scratch: P equal at the two
// volumes, as b|Pᴸ − Pⱽ|/RT (the liquid's P moves by its stiffness, so a
// few pascals' Psat far below Tc can't be held relative to itself), and
// ln f = F_n + ln(RT/V) equal, both from the model's residual. It returns
// both gaps over their floor: 1e-11, or 64 ulps of Vᴸ through the
// liquid's stiffness bVᴸ|∂P/∂V|/RT where that's more (at 10 K one ulp of
// n-butane's liquid volume moves b·P/RT by 4e-12).
fn saturated_check(m thermo.Model, s envelope.Saturated) (f64, f64) {
	pl := thermo.pressure(m, s.t, s.v_liquid, [1.0])
	pv := thermo.pressure(m, s.t, s.v_vapour, [1.0])
	b := m.min_volume([1.0])
	rl := m.residual(s.t, s.v_liquid, [1.0])
	rv := m.residual(s.t, s.v_vapour, [1.0])
	fl := rl.f_n[0] + math.log(thermo.r_gas * s.t / s.v_liquid)
	fv := rv.f_n[0] + math.log(thermo.r_gas * s.t / s.v_vapour)
	h := 1e-7 * s.v_liquid
	dpdv := (thermo.pressure(m, s.t, s.v_liquid + h, [1.0]) - thermo.pressure(m, s.t, s.v_liquid - h,
		[1.0])) / (2.0 * h)
	stiff := b * s.v_liquid * math.abs(dpdv) / (thermo.r_gas * s.t)
	floor := math.max(1e-11, 64.0 * 2.220446049250313e-16 * stiff)
	return b * math.abs(pl - pv) / (thermo.r_gas * s.t) / floor, math.abs(fl - fv) / floor
}

fn test_a_saturation_line_to_its_critical_point() {
	m := pr(['n-butane'])!
	l := envelope.saturation_line(m, 200.0)!
	crit := l.critical
	// PR's own critical point is n-butane's Tc and Pc
	comp := comps_of(['n-butane'])![0]
	assert math.abs(crit.t / comp.tc - 1.0) <= 1e-10
	assert math.abs(l.points.last().t - crit.t) == 0.0
	mut prev := 0.0
	for s in l.points[..l.points.len - 1] {
		dp, df := saturated_check(m, s)
		assert dp <= 1.0 && df <= 1.0, '${s.t}: ${dp} ${df}'
		assert s.v_vapour > s.v_liquid
		assert s.t > prev
		prev = s.t
	}
	// it reaches the critical point: its last traced point a thousandth
	// in ln(Vⱽ/Vᴸ) from it, located to 2.4e-9 (the points grow
	// ill-conditioned there, the trivial solution Vᴸ = Vⱽ meeting the line)
	last := l.points[l.points.len - 2]
	assert math.abs(math.log(last.v_vapour / last.v_liquid) - 1e-3) <= 1e-5
	assert crit.t - last.t < 1e-4 * crit.t
}

fn test_psat_near_tc_and_far_below() {
	m := pr(['n-butane'])!
	tc := comps_of(['n-butane'])![0].tc
	// thermo's saturation_pressure where it answers, and each from scratch
	for f in [0.3, 0.5, 0.7, 0.85, 0.9, 0.95, 0.99] {
		s := envelope.saturation_pressure(m, f * tc)!
		dp, df := saturated_check(m, s)
		assert dp <= 1.0 && df <= 1.0, '${f}: ${dp} ${df}'
		ps := thermo.saturation_pressure(m, f * tc)!
		assert math.abs(s.p / ps - 1.0) <= 1e-9, '${f}: ${s.p} ${ps}'
	}
	// M10a's carried item: at Tc(1 − 1e-6) thermo's fails, this answers
	for f in [1.0 - 1e-6, 1.0 - 1e-8] {
		if _ := thermo.saturation_pressure(m, f * tc) {
		} else {
			// thermo's may fail here; this one must not
		}
		s := envelope.saturation_pressure(m, f * tc)!
		dp, df := saturated_check(m, s)
		assert dp <= 1.0 && df <= 1.0, '${f}: ${dp} ${df}'
		assert s.v_vapour > s.v_liquid
		assert s.p < comp_pc(m) && s.p > 0.99 * comp_pc(m)
	}
	// and below 10 K: 1.9e-158 Pa at 10 K, from scratch
	s10 := envelope.saturation_pressure(m, 10.0)!
	dp, df := saturated_check(m, s10)
	assert dp <= 1.0 && df <= 1.0, '${dp} ${df}'
	assert s10.p > 0.0 && s10.p < 1e-150
	// where Psat is below the smallest double, it says so
	if s := envelope.saturation_pressure(m, 2.0) {
		assert false, '${s.p}'
	} else {
		assert err.msg().contains('below the smallest double'), err.msg()
	}
	// at or above Tc, and for a mixture, refused
	if _ := envelope.saturation_pressure(m, 1.001 * tc) {
		assert false
	} else {
		assert err.msg().contains('not below the critical point')
	}
	two := pr(['methane', 'ethane'])!
	if _ := envelope.saturation_pressure(two, 150.0) {
		assert false
	} else {
		assert err.msg().contains('pure fluid')
	}
}

fn comp_pc(m thermo.Model) f64 {
	return m.components()[0].pc
}
