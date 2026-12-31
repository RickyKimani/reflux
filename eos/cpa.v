module eos

import math
import numeric
import thermo

// Cpa is the Cubic-Plus-Association equation of state in Kontogeorgis et
// al.'s simplified form ("Ten years with CPA", parts 1 and 2, Ind. Eng.
// Chem. Res. 45, 2006), D8: SRK's physical term plus Wertheim's
// association (D4, association.v),
//
//     F = −n·ln(1 − B/V) − A/(R·T·B)·ln(1 + B/V) + Fᵃˢˢᵒᶜ,
//
// with B = Σnᵢbᵢ, A = ΣΣnᵢnⱼ√(aᵢaⱼ)(1 − kᵢⱼ(T)), aᵢ = a₀ᵢ(1 + c₁ᵢ(1 −
// √(T/Tcᵢ)))², and the association strengths Δᵢⱼ = g·Kᵢⱼ(T) on the
// simplified contact value g = 1/(1 − 1.9η), η = B/(4V), with Kᵢⱼ's size
// bᵢⱼ = (bᵢ + bⱼ)/2. The physical term is its own copy of SRK's.
//
// What depends on T and n alone is computed once (CpaMix), F's V-derivatives
// come from it in 1/V, and its gradient in T and n is by hand (cpa_gradient),
// written once for numbers and for jets, whose sweeps are the second
// derivatives (M16's D3). A state where X can't be solved gives NaNs, which
// the volume solvers and flashes refuse (thermo.Model's methods can't fail).
pub struct Cpa {
pub:
	comps []CpaComponent
	rule  Rule
mut:
	assoc Association
	kij   []Param // nc×nc, on a
	size  []f64   // bᵢⱼ, nc×nc
	b     []f64
}

// CpaComponent is a compound's CPA parameters: a₀ (Pa·m⁶/mol²), b
// (m³/mol), c₁, with Tc in aᵢ(T) the component's own (the papers'
// experimental Tc for an associating compound; Tcm for an inert one given
// by its conventional parameters, Table A2), and its association.
pub struct CpaComponent {
pub:
	comp  thermo.Component
	a0    f64
	b     f64
	c1    f64
	assoc AssocComponent
}

// CpaPair is a kᵢⱼ on a, which may depend on T (D9).
pub struct CpaPair {
pub:
	i int
	j int
	k Param
}

// cpa is the model over comps, with kᵢⱼ by pairs (0 where none is given),
// the combining rule for two self-associating components, and cross pairs
// for solvation or fitted cross association.
pub fn cpa(comps []CpaComponent, pairs []CpaPair, rule Rule, cross []CrossPair) !Cpa {
	nc := comps.len
	if nc == 0 {
		return refuse('CPA', 'it needs at least one component')
	}
	for i, c in comps {
		if !(c.a0 > 0.0) || !(c.b > 0.0) || !math.is_finite(c.a0) || !math.is_finite(c.b) {
			return refuse('CPA', '${c.comp.name} (component ${i}) needs a positive, finite a₀ and b, not ${c.a0} Pa·m⁶/mol² and ${c.b} m³/mol')
		}
		if !math.is_finite(c.c1) || !(c.comp.tc > 0.0) || !math.is_finite(c.comp.tc) {
			return refuse('CPA', '${c.comp.name} (component ${i}) needs a finite c₁ and a positive Tc, not ${c.c1} and ${c.comp.tc} K')
		}
	}
	mut kij := []Param{len: nc * nc, init: constant(0.0)}
	mut given := []bool{len: nc * nc}
	for p in pairs {
		if p.i < 0 || p.j < 0 || p.i >= nc || p.j >= nc || p.i == p.j {
			return refuse('CPA', 'a kᵢⱼ names components ${p.i} and ${p.j}, of ${nc}: it needs two different ones')
		}
		if given[p.i * nc + p.j] {
			return refuse('CPA', '${comps[p.i].comp.name} and ${comps[p.j].comp.name} have two kᵢⱼ')
		}
		given[p.i * nc + p.j] = true
		given[p.j * nc + p.i] = true
		kij[p.i * nc + p.j] = p.k
		kij[p.j * nc + p.i] = p.k
	}
	b := comps.map(it.b)
	return Cpa{
		comps: comps
		rule:  rule
		assoc: association(comps.map(it.assoc), rule, cross)!
		kij:   kij
		size:  []f64{len: nc * nc, init: 0.5 * (b[index / nc] + b[index % nc])}
		b:     b
	}
}

// components implements thermo.Model.
pub fn (m &Cpa) components() []thermo.Component {
	return m.comps.map(it.comp)
}

// min_volume implements thermo.Model: the covolume B, where SRK's
// repulsion diverges (g's pole, at 0.475B, lies below it).
pub fn (m &Cpa) min_volume(n []f64) f64 {
	mut s := 0.0
	for i, x in n {
		s += x * m.b[i]
	}
	return s
}

// cpa_tr_floor is D6's floor: no state below this fraction of the
// mixture's mole-fraction mean Tc. The root scan (cpa_test.v) finds the
// solvers miss the stable root only at 0.10 Tc (methanol, 51 K), and every
// compound of Kontogeorgis et al.'s is solid below 0.3 Tc.
pub const cpa_tr_floor = 0.15

// branches implements thermo.Branches: no split (the scan finds the
// solvers keep to their branches), and no state below D6's floor.
pub fn (m &Cpa) branches(t f64, n []f64) thermo.BranchLimits {
	mut nt := 0.0
	mut tcm := 0.0
	for i, x in n {
		nt += x
		tcm += x * m.comps[i].comp.tc
	}
	return thermo.BranchLimits{
		no_state: !(t >= cpa_tr_floor * tcm / nt)
	}
}

// cpa_eta is 1.9/4: the contact value is g = 1/(1 − cpa_eta·B/V).
const cpa_eta = 1.9 / 4.0

// CpaMix is what CPA needs of T and n alone, with what its T-derivatives need: B, α =
// A/(RT) and the association strengths.
struct CpaMix[N] {
mut:
	nt  N // Σnᵢ
	b   N // B
	a   N // α, mol·m³
	a_t N
	a_n []N // ½·∂α/∂nᵢ
	k   []N // Kᵢⱼ, nc×nc, where they associate
	k_t []N
}

fn cpa_mix[N](m &Cpa, t N, n []N) CpaMix[N] {
	nc := n.len
	mut q := CpaMix[N]{
		a_n: []N{len: nc}
	}
	mut s := []N{len: nc} // √aᵢ
	mut s_t := []N{len: nc}
	for i in 0 .. nc {
		c := &m.comps[i]
		r := nsqrt[N](times[N](t, 1.0 / c.comp.tc))
		root := math.sqrt(c.a0)
		s[i] = times[N](r, -root * c.c1)
		s_t[i] = times[N](s[i] / t, 0.5)
		s[i] = plus[N](s[i], root * (1.0 + c.c1))
		q.nt = q.nt + n[i]
		q.b = q.b + times[N](n[i], m.b[i])
	}
	mut a_t := lift[N](0.0)
	for i in 0 .. nc {
		mut sum := lift[N](0.0) // Σⱼnⱼ√aⱼ(1 − kᵢⱼ)
		mut sum_t := lift[N](0.0)
		for j in 0 .. nc {
			p := &m.kij[i * nc + j]
			ns := n[j] * s[j]
			if p.is_constant() {
				sum = sum + times[N](ns, 1.0 - p.c)
			} else {
				k, k_t := param_at[N](p, t)
				sum = sum + ns * plus[N](times[N](k, -1.0), 1.0)
				sum_t = sum_t - ns * k_t
			}
		}
		q.a_n[i] = s[i] * sum
		q.a = q.a + n[i] * q.a_n[i]
		a_t = a_t + n[i] * (times[N](s_t[i] * sum, 2.0) + s[i] * sum_t)
	}
	rt := lift[N](1.0) / times[N](t, thermo.r_gas)
	q.a = q.a * rt
	q.a_t = a_t * rt - q.a / t
	for i in 0 .. nc {
		q.a_n[i] = q.a_n[i] * rt
	}
	if m.assoc.associates() {
		q.k = []N{len: nc * nc}
		q.k_t = []N{len: nc * nc}
		strengths_at[N](&m.assoc, t, m.size, mut q.k, mut q.k_t)
	}
	return q
}

// cpa_gradient is ∂F/∂T, with ∂F/∂nᵢ into f_n, at u = 1/V and the fractions x, by F's slopes
// in N, B and α. X is held fixed, ∂Q/∂X being zero, and the parts of Q in nᵢ alone come to
// mᵍ·ln Xᵍ by the mass action law.
fn cpa_gradient[N](m &Cpa, q &CpaMix[N], u N, n []N, x []N, mut f_n []N) N {
	one := lift[N](1.0)
	y := q.b * u
	l1 := nlog[N](plus[N](times[N](y, -1.0), 1.0)) // ln(1 − B/V), −∂F/∂N
	l2 := nlog[N](plus[N](y, 1.0)) / q.b // ln(1 + B/V)/B, −∂F/∂α
	mut f_b := q.nt * u / plus[N](times[N](y, -1.0), 1.0) + q.a / q.b * (l2 - u / plus[N](y, 1.0))
	mut f_t := times[N](q.a_t * l2, -1.0)
	if m.assoc.links.len > 0 {
		g := one / plus[N](times[N](y, -cpa_eta), 1.0)
		mut s, mut s_t := lift[N](0.0), lift[N](0.0) // Q's sum over links, −u·g apart
		for l in m.assoc.links {
			ij := l.i * n.len + l.j
			w := times[N](n[l.i] * n[l.j] * x[l.g] * x[l.h], l.half * m.assoc.groups[l.g].m * m.assoc.groups[l.h].m)
			s = s + w * q.k[ij]
			s_t = s_t + w * q.k_t[ij]
		}
		ug := u * g
		f_b = f_b - times[N](ug * ug * s, cpa_eta)
		f_t = f_t - ug * s_t
	}
	for i in 0 .. n.len {
		f_n[i] = times[N](f_b, m.b[i]) - l1 - times[N](q.a_n[i] * l2, 2.0)
	}
	// x is empty where nothing bonds, though a compound of acceptors alone has its sites.
	for g, xg in x {
		gr := m.assoc.groups[g]
		f_n[gr.comp] = f_n[gr.comp] + times[N](nlog[N](xg), gr.m)
	}
	return f_t
}

// CpaVolume is F at fixed T and n as a function of V: CpaMix, and the association's
// fractions, kept from one volume to the next.
struct CpaVolume {
	m &Cpa
	n []f64
	q CpaMix[f64]
mut:
	bond &Bonded = unsafe { nil }
}

fn (m &Cpa) at_tn(t f64, n []f64) &CpaVolume {
	return &CpaVolume{
		m:    m
		n:    n
		q:    cpa_mix[f64](m, t, n)
		bond: if m.assoc.associates() { m.assoc.bonded(n) } else { &Bonded(unsafe { nil }) }
	}
}

// volume_function implements thermo.Model.
pub fn (m &Cpa) volume_function(t f64, n []f64) thermo.VolumeFunction {
	return m.at_tn(t, n)
}

// at is F, F_V and F_VV, by F's derivatives in u = 1/V.
fn (c &CpaVolume) at(v f64) thermo.VolumeDerivs {
	u := 1.0 / v
	f := c.along_u(u)
	return thermo.VolumeDerivs{
		f:    f.v
		f_v:  -f.d * u * u
		f_vv: u * u * u * (2.0 * f.d + u * f.dd)
	}
}

fn (c &CpaVolume) along_u(u f64) numeric.Jet {
	q := &c.q
	y := q.b * u
	r1, r2 := 1.0 / (1.0 - y), 1.0 / (1.0 + y)
	f := numeric.Jet{
		v:  -q.nt * math.log(1.0 - y) - q.a / q.b * math.log(1.0 + y)
		d:  q.nt * q.b * r1 - q.a * r2
		dd: q.b * (q.nt * q.b * r1 * r1 + q.a * r2 * r2)
	}
	if c.m.assoc.links.len == 0 {
		return f
	}
	// u·g and its derivatives: δᵍʰ is this times Kᵢⱼ.
	g := 1.0 / (1.0 - cpa_eta * y)
	ug := numeric.Jet{u * g, g * g, 2.0 * cpa_eta * q.b * g * g * g}
	mut b := unsafe { c.bond }
	for l in c.m.assoc.links {
		b.put(l.g, l.h, times(ug, q.k[l.i * c.n.len + l.j]))
	}
	return f + (b.along_u() or { nan_jet() })
}

fn (c &CpaVolume) residual(v f64) thermo.Residual {
	d := c.at(v)
	mut f_n := []f64{len: c.n.len, init: d.f}
	mut f_t := d.f // NaN where X wasn't found
	if !math.is_nan(d.f) {
		x := if c.m.assoc.links.len > 0 { c.bond.x } else { []f64{} }
		f_t = cpa_gradient[f64](c.m, &c.q, 1.0 / v, c.n, x, mut f_n)
	}
	return thermo.Residual{
		f:    d.f
		f_v:  d.f_v
		f_vv: d.f_vv
		f_t:  f_t
		f_n:  f_n
	}
}

// residual implements thermo.Model.
pub fn (m &Cpa) residual(t f64, v f64, n []f64) thermo.Residual {
	return m.at_tn(t, n).residual(v)
}

// residual2 implements thermo.Model.
pub fn (m &Cpa) residual2(t f64, v f64, n []f64) thermo.Residual2 {
	c := m.at_tn(t, n)
	return sweeps(c, c.residual(v), t, v, n)
}

// gradient_along implements Gradient.
fn (c &CpaVolume) gradient_along(t numeric.Jet, u numeric.Jet, n []numeric.Jet, mut f_n []numeric.Jet) numeric.Jet {
	q := cpa_mix[numeric.Jet](c.m, t, n)
	links := c.m.assoc.links
	mut x := []numeric.Jet{}
	if links.len > 0 {
		ug := u * over(plus(times(q.b * u, -cpa_eta), 1.0))
		mut d := []numeric.Jet{cap: links.len}
		for l in links {
			d << ug * q.k[l.i * n.len + l.j]
		}
		x = c.bond.moved(links, c.m.assoc.amounts(n), d)
	}
	return cpa_gradient[numeric.Jet](c.m, &q, u, n, x, mut f_n)
}
