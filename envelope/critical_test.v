// Critical points (M12 step 9, criterion 7): each one's conditions checked
// from scratch, pure fluids' against the model's own constants and teqp's,
// binary critical curves against teqp's (tools/gen_m12_critical.py), on PR
// and PC-SAFT, and a composition with more than one.
import envelope
import eos
import flash
import math
import numeric
import os
import thermo
import x.json2

const fixture = os.join_path(@VMODROOT, 'testdata', 'm12_critical.json')

fn load() !map[string]json2.Any {
	return json2.decode[json2.Any](os.read_file(fixture)!)!.as_map()
}

fn pr_comp(fx map[string]json2.Any, name string) !thermo.Component {
	r := fx['pr']!.as_map()[name]!.as_map()
	return thermo.Component{
		name:  name
		tc:    r['tc']!.f64()
		pc:    r['pc']!.f64()
		omega: r['omega']!.f64()
		mw:    0.1
	}
}

fn saft_comp(fx map[string]json2.Any, name string) !eos.PcSaftComponent {
	r := fx['pcsaft']!.as_map()[name]!.as_map()
	return eos.PcSaftComponent{
		comp:  thermo.Component{
			name:  name
			tc:    r['tc']!.f64()
			pc:    5e6
			omega: 0.0
			mw:    0.1
		}
		m:     r['m']!.f64()
		sigma: r['sigma']!.f64()
		eps:   r['eps']!.f64()
	}
}

fn model_of(fx map[string]json2.Any, kind string, names []string, k f64) !thermo.Model {
	if kind == 'PR' {
		mut comps := []thermo.Component{}
		for n in names {
			comps << pr_comp(fx, n)!
		}
		kij := if names.len == 2 { [0.0, k, k, 0.0] } else { []f64{len: names.len * names.len} }
		return thermo.new_cubic(.pr, comps, kij: kij)!
	}
	mut comps := []eos.PcSaftComponent{}
	for n in names {
		comps << saft_comp(fx, n)!
	}
	pairs := if names.len == 2 {
		[eos.PcSaftPair{
			i: 0
			j: 1
			k: eos.constant(k)
		}]
	} else {
		[]eos.PcSaftPair{}
	}
	return eos.pcsaft(comps, pairs, [])!
}

// hessian is ∂²(A/RT)/∂nᵢ∂nⱼ at fixed T and V, the ideal gas's δᵢⱼ/nᵢ
// with F's, from the model's residual2 alone.
fn hessian(m thermo.Model, t f64, v f64, n []f64) []f64 {
	nc := n.len
	r := m.residual2(t, v, n)
	mut h := []f64{len: nc * nc}
	for i in 0 .. nc {
		for j in 0 .. nc {
			h[i * nc + j] = r.f_nn[i * nc + j]
		}
		h[i * nc + i] += 1.0 / n[i]
	}
	return h
}

// helmholtz is A/RT along n + sΔn at fixed T and V, up to terms linear in
// n: F plus Σ nᵢ ln nᵢ, from F's value alone.
fn helmholtz(m thermo.Model, t f64, v f64, n []f64, dn []f64, s f64) f64 {
	mut x := n.clone()
	for i in 0 .. n.len {
		x[i] += s * dn[i]
	}
	mut a := m.residual(t, v, x).f
	for xi in x {
		a += xi * math.log(xi)
	}
	return a
}

// conditions checks a critical point from scratch: the Hessian's
// determinant against its diagonal's product (Heidemann and Khalil's
// first condition), its null vector by LU with one equation replaced, and
// the second and third differences of A/RT itself along it, by values of
// F alone. It returns the three, each relative to its scale.
fn conditions(m thermo.Model, t f64, v f64, z []f64) !(f64, f64, f64) {
	nc := z.len
	h := hessian(m, t, v, z)
	mut scaled := []f64{len: nc * nc}
	for i in 0 .. nc {
		for j in 0 .. nc {
			scaled[i * nc + j] = h[i * nc + j] / math.sqrt(h[i * nc + i] * h[j * nc + j])
		}
	}
	// singular to working precision: its determinant is zero
	det := if lu := numeric.lu_factor(scaled, nc) { lu.det() } else { 0.0 }
	// the null vector: H Δn = 0 with Δn₀ = 1, its first row dropped
	mut dn := []f64{len: nc}
	dn[0] = 1.0
	if nc > 1 {
		mut a := []f64{len: (nc - 1) * (nc - 1)}
		mut b := []f64{len: nc - 1}
		for i in 1 .. nc {
			for j in 1 .. nc {
				a[(i - 1) * (nc - 1) + j - 1] = h[i * nc + j]
			}
			b[i - 1] = -h[i * nc]
		}
		rest := numeric.lu_factor(a, nc - 1)!.solve(b)!
		for i in 1 .. nc {
			dn[i] = rest[i - 1]
		}
	}
	norm := math.sqrt(numeric.dot(dn, dn))
	mut lim := 1.0
	for i in 0 .. nc {
		dn[i] /= norm
		lim = math.min(lim, z[i] / math.abs(dn[i]))
	}
	// second and third differences of A/RT along Δn, against Σ Δnᵢ²/zᵢ
	// and Σ |Δnᵢ|³/zᵢ², the ideal gas's own
	// the second by five points at a two-hundredth of the way to a
	// component's running out (truncation h⁴, rounding ε·A/h²); the third
	// at a fiftieth (truncation h², rounding ε·A/h³)
	h2 := 0.005 * lim
	g := [-2.0, -1.0, 0.0, 1.0, 2.0].map(helmholtz(m, t, v, z, dn, it * h2))
	second := (-g[4] + 16.0 * g[3] - 30.0 * g[2] + 16.0 * g[1] - g[0]) / (12.0 * h2 * h2)
	hs := 0.02 * lim
	f := [-2.0, -1.0, 0.0, 1.0, 2.0].map(helmholtz(m, t, v, z, dn, it * hs))
	third := (f[4] - 2.0 * f[3] + 2.0 * f[1] - f[0]) / (2.0 * hs * hs * hs)
	mut s2, mut s3 := 0.0, 0.0
	for i in 0 .. nc {
		s2 += dn[i] * dn[i] / z[i]
		s3 += math.abs(dn[i] * dn[i] * dn[i]) / (z[i] * z[i])
	}
	return det, second / s2, third / s3
}

fn test_pure_fluids() {
	fx := load()!
	mut worst := []f64{len: 3}
	for r in fx['pure']!.as_array() {
		p := r.as_map()
		kind := p['model']!.str()
		name := p['name']!.str()
		m := model_of(fx, kind, [name], 0.0)!
		cs := envelope.critical_points(m, [1.0])!
		assert cs.len == 1, '${kind} ${name}: ${cs}'
		c := cs[0]
		assert c.stable
		// teqp's, by Newton on the exact conditions
		dt := math.abs(c.t / p['t']!.f64() - 1.0)
		dp := math.abs(c.p / p['p']!.f64() - 1.0)
		dv := math.abs(c.v * p['rho']!.f64() - 1.0)
		worst[0] = math.max(worst[0], dt)
		worst[1] = math.max(worst[1], dp)
		worst[2] = math.max(worst[2], dv)
		// criterion 7: each pure model's own critical point to 1e-10
		assert dt <= 1e-10 && dp <= 1e-10 && dv <= 1e-10, '${kind} ${name}: ${dt} ${dp} ${dv}'
		if kind == 'PR' {
			// PR's own is the component's Tc and Pc, by its construction:
			// its Ωa and Ωb solved to rounding
			comp := pr_comp(fx, name)!
			assert math.abs(c.t / comp.tc - 1.0) <= 1e-10
			assert math.abs(c.p / comp.pc - 1.0) <= 1e-10
		}
		// ∂P/∂V and ∂²P/∂V² zero, the pure fluid's form of the conditions,
		// from F: P's derivatives by thermo, its second by differences
		pd := thermo.pressure_derivs(m, c.t, c.v, [1.0])
		h := 1e-4 * c.v
		d2 := (thermo.pressure_derivs(m, c.t, c.v + h, [1.0]).dp_dv - thermo.pressure_derivs(m,
			c.t, c.v - h, [1.0]).dp_dv) / (2.0 * h)
		assert math.abs(pd.dp_dv * c.v / c.p) <= 1e-9, '${pd.dp_dv * c.v / c.p}'
		assert math.abs(d2 * c.v * c.v / c.p) <= 1e-6, '${d2 * c.v * c.v / c.p}'
	}
	// measured: 1.7e-13, 1.1e-12, 2.1e-12
	println('pure: T ${worst[0]:.2g}, P ${worst[1]:.2g}, V ${worst[2]:.2g}')
}

fn test_binary_critical_curves_against_teqp() {
	fx := load()!
	mut worst := []f64{len: 3}
	mut checked := 0
	for cv in fx['curves']!.as_array() {
		c := cv.as_map()
		kind := c['model']!.str()
		names := c['names']!.as_array().map(it.str())
		m := model_of(fx, kind, names, c['kij']!.f64())!
		for pv in c['points']!.as_array() {
			p := pv.as_map()
			z := p['x']!.as_array().map(it.f64())
			cs := envelope.critical_points(m, z)!
			// teqp's point is one of ours: the one nearest in T
			assert cs.len > 0, '${kind} ${names} at ${z}'
			mut best := cs[0]
			for x in cs {
				if math.abs(x.t - p['t']!.f64()) < math.abs(best.t - p['t']!.f64()) {
					best = x
				}
			}
			dt := math.abs(best.t / p['t']!.f64() - 1.0)
			dp := math.abs(best.p / p['p']!.f64() - 1.0)
			dv := math.abs(best.v * p['rho']!.f64() - 1.0)
			worst[0] = math.max(worst[0], dt)
			worst[1] = math.max(worst[1], dp)
			worst[2] = math.max(worst[2], dv)
			// criterion 7: within 1e-8
			assert dt <= 1e-8 && dp <= 1e-8 && dv <= 1e-8, '${kind} ${names} at ${z}: ${dt} ${dp} ${dv}'
			// and its conditions from scratch
			det, second, third := conditions(m, best.t, best.v, best.z)!
			assert math.abs(det) <= 1e-9, '${det}'
			assert math.abs(second) <= 1e-6, '${second}'
			assert math.abs(third) <= 1e-3, '${third}'
			checked++
		}
	}
	assert checked == 60
	println("teqp's binaries: T ${worst[0]:.2g}, P ${worst[1]:.2g}, V ${worst[2]:.2g}")
}

fn test_more_than_one_critical_point() {
	// Heidemann and Khalil's methane–H₂S (1980), SRK with kᵢⱼ 0.08: one
	// critical point at their two compositions, two at half, 43 K apart at
	// 178 and 145 bar. (A third, at 210 K and 9,300 bar, 1.05 covolumes, is
	// on a branch the scans' branches only cross near the covolume: a trace
	// passes onto it or not by its steps, so it may be found or not; step
	// 16's look inside the steps beside C's least |C| finds it here. Where
	// it's found it's that point, and meets the conditions as the others.)
	ch4 := thermo.Component{
		name:  'methane'
		tc:    190.564
		pc:    4.599e6
		omega: 0.0115
		mw:    0.016
	}
	h2s := thermo.Component{
		name:  'hydrogen sulfide'
		tc:    373.53
		pc:    8.963e6
		omega: 0.0942
		mw:    0.034
	}
	m := thermo.new_cubic(.srk, [ch4, h2s], kij: [0.0, 0.08, 0.08, 0.0])!
	for x, count in {
		0.0525: 1
		0.933:  1
		0.5:    2
	} {
		cs := envelope.critical_points(m, [1.0 - x, x])!
		mut held := cs.clone()
		if x == 0.5 && cs.len == 3 {
			// the third, the covolume's: the lowest T, at thousands of bar
			assert math.abs(cs[0].t - 210.0) <= 1.0 && cs[0].p >= 9.2e8 && cs[0].p <= 9.4e8, '${cs[0]}'
			held = cs[1..].clone()
		}
		assert held.len == count, 'H₂S ${x}: ${cs.map('${it.t} K ${it.p} Pa')}'
		for c in cs {
			det, second, third := conditions(m, c.t, c.v, c.z)!
			assert math.abs(det) <= 1e-9, '${det}'
			assert math.abs(second) <= 1e-6, '${second}'
			assert math.abs(third) <= 1e-3, '${third}'
			// sorted by T, each with its P; each one phase at its T and P
			assert c.p > 0.0
			assert c.stable
		}
		for i in 1 .. cs.len {
			assert cs[i].t > cs[i - 1].t
		}
	}
}

fn test_no_point_where_two_eigenvalues_cross() {
	// On ternaries the spinodal's two smallest eigenvalues cross, and the
	// cubic condition jumps through zero there with no critical point:
	// every point returned meets the conditions from scratch.
	fx := load()!
	m := model_of(fx, 'PR', ['methane', 'n-decane', 'carbon dioxide'], 0.0)!
	mut total := 0
	for z in [[0.3, 0.2, 0.5], [0.6, 0.3, 0.1], [0.1, 0.45, 0.45], [0.8, 0.1, 0.1]] {
		cs := envelope.critical_points(m, z)!
		for c in cs {
			det, second, third := conditions(m, c.t, c.v, c.z)!
			assert math.abs(det) <= 1e-9, '${z} ${c.t}: ${det}'
			assert math.abs(second) <= 1e-6, '${z} ${c.t}: ${second}'
			assert math.abs(third) <= 1e-3, '${z} ${c.t}: ${third}'
		}
		total += cs.len
	}
	assert total >= 4
}

fn test_unstable_critical_points() {
	// CO₂–n-decane on PR with kᵢⱼ 0.114, at 95% CO₂: two critical points
	// inside a liquid–liquid region, each unstable, which a PT flash at its
	// T and P confirms by splitting
	fx := load()!
	m := model_of(fx, 'PR', ['carbon dioxide', 'n-decane'], 0.114)!
	z := [0.95, 0.05]
	cs := envelope.critical_points(m, z)!
	assert cs.len == 2, '${cs.len}'
	for c in cs {
		det, second, third := conditions(m, c.t, c.v, c.z)!
		assert math.abs(det) <= 1e-9, '${det}'
		assert math.abs(second) <= 1e-6, '${second}'
		assert math.abs(third) <= 1e-3, '${third}'
		assert !c.stable
		r := flash.pt(thermo.by_roots(m), c.t, c.p, z)!
		assert r.phases.len >= 2, '${c.t} K, ${c.p} Pa'
	}
	// at 90% it has one, stable
	one := envelope.critical_points(m, [0.9, 0.1])!
	assert one.len == 1 && one[0].stable
}

fn test_refusals() {
	fx := load()!
	m := model_of(fx, 'PR', ['methane', 'carbon dioxide'], 0.0)!
	for z in [[1.0], [0.5, math.nan()], [-0.5, 1.5], [0.0, 0.0]] {
		if _ := envelope.critical_points(m, z) {
			assert false, '${z}'
		} else {
			assert err is envelope.EnvelopeError, err.msg()
		}
	}
	if _ := envelope.critical_points(m, [0.5, 0.5], scan: []) {
		assert false
	} else {
		assert err.msg().contains('scan')
	}
	if _ := envelope.critical_points(m, [0.5, 0.5], scan: [-1.0]) {
		assert false
	} else {
		assert err.msg().contains('scan temperature')
	}
	// a component absent is left out of the conditions: methane's own point
	cs := envelope.critical_points(m, [1.0, 0.0])!
	assert cs.len == 1 && math.abs(cs[0].t / 190.564 - 1.0) <= 1e-10
}
