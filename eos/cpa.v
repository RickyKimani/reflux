module eos

import math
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
// bᵢⱼ = (bᵢ + bⱼ)/2. The physical term is its own copy of SRK's (D10's
// reason: the cubic's isn't written for hyper-duals).
//
// Every derivative is exact: F is evaluated on hyper-duals (hd.v), and the
// association's fractions X carry their first derivatives from one solve
// (association.v). A state where X can't be solved gives NaNs, which the
// volume solvers and flashes refuse (thermo.Model's methods can't fail).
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

// physical is SRK's term on hyper-duals: −N·ln(1 − B/V) − A/(RTB)·ln(1 +
// B/V), and B for the contact value.
fn (m &Cpa) physical(t Hd, v Hd, n []Hd) (Hd, Hd) {
	nc := n.len
	mut sa := []Hd{len: nc} // √aᵢ
	for i, c in m.comps {
		s := t.scale(1.0 / c.comp.tc).sqrt()
		sa[i] = (s.neg().add(1.0).scale(c.c1)).add(1.0).scale(math.sqrt(c.a0))
	}
	mut a := hd(0.0)
	mut b := hd(0.0)
	mut nt := hd(0.0)
	for i in 0 .. nc {
		b = b + n[i].scale(m.b[i])
		nt = nt + n[i]
		for j in 0 .. nc {
			k := m.kij[i * nc + j]
			kj := if k.is_constant() { hd(k.c) } else { jet_hd(k.at(t.re), t) }
			a = a + n[i] * n[j] * sa[i] * sa[j] * kj.neg().add(1.0)
		}
	}
	bv := b / v
	f := (nt * bv.neg().add(1.0).log()).neg() - a / (t.scale(thermo.r_gas) * b) * bv.add(1.0).log()
	return f, b
}

// delta is Δᵢⱼ = g·Kᵢⱼ on hyper-duals.
fn (m &Cpa) delta(t Hd, v Hd, b Hd) []Hd {
	g := (b / v).scale(-1.9 / 4.0).add(1.0).inv()
	return m.assoc.strengths(t, m.size).map(it * g)
}

// CpaAt is the model at one (T, V, n)'s real parts, its fractions solved:
// what every hyper-dual sweep there differentiates.
struct CpaAt {
	m  &Cpa
	x  []f64
	ok bool
}

fn (m &Cpa) prepare(t f64, v f64, n []f64) CpaAt {
	if !m.assoc.associates() {
		return CpaAt{m, []f64{}, true}
	}
	nh := n.map(hd(it))
	_, b := m.physical(hd(t), hd(v), nh)
	d := m.delta(hd(t), hd(v), b).map(it.re)
	x := m.assoc.solve(v, n, d) or { return CpaAt{m, []f64{}, false} }
	return CpaAt{m, x, true}
}

fn (w CpaAt) f_hd(t Hd, v Hd, n []Hd) Hd {
	if !w.ok {
		return hd_nan()
	}
	f, b := w.m.physical(t, v, n)
	if w.x.len == 0 {
		return f
	}
	fa := w.m.assoc.energy(v, n, w.m.delta(t, v, b), w.x) or { return hd_nan() }
	return f + fa
}

// residual implements thermo.Model.
pub fn (m &Cpa) residual(t f64, v f64, n []f64) thermo.Residual {
	return residual_of(m.prepare(t, v, n), t, v, n)
}

// residual2 implements thermo.Model.
pub fn (m &Cpa) residual2(t f64, v f64, n []f64) thermo.Residual2 {
	return residual2_of(m.prepare(t, v, n), t, v, n)
}

// CpaVolume is F at fixed T and n as a function of V: the fractions are
// solved again at each V, the strengths' T part kept.
struct CpaVolume {
	m &Cpa
	t f64
	n []f64
}

// volume_function implements thermo.Model.
pub fn (m &Cpa) volume_function(t f64, n []f64) thermo.VolumeFunction {
	return CpaVolume{m, t, n}
}

fn (c CpaVolume) at(v f64) thermo.VolumeDerivs {
	return volume_derivs_of(c.m.prepare(c.t, v, c.n), c.t, v, c.n)
}

fn (c CpaVolume) residual(v f64) thermo.Residual {
	return c.m.residual(c.t, v, c.n)
}
