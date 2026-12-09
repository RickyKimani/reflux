module eos

import math
import thermo

// PcSaft is Gross and Sadowski's perturbed-chain SAFT (D7): the hard chain
// and dispersion of Ind. Eng. Chem. Res. 40, 1244–1260 (2001), and the
// association of Ind. Eng. Chem. Res. 41, 5510–5515 (2002), by D4's
// Wertheim term. No polar terms. With N = Σnᵢ, xᵢ = nᵢ/N and ρ the number
// density in Å⁻³, ρ = N·N_A·1e-30/V,
//
//     F = N(a_hc + a_disp) + Fᵃˢˢᵒᶜ,
//     dᵢ = σᵢ(1 − 0.12·exp(−3εᵢ/kT)),  ζₖ = (π/6)ρ·Σxᵢmᵢdᵢᵏ,  η = ζ₃,
//     a_hs = [3ζ₁ζ₂/(1 − ζ₃) + ζ₂³/(ζ₃(1 − ζ₃)²) + (ζ₂³/ζ₃² − ζ₀)ln(1 − ζ₃)]/ζ₀,
//     gᵢⱼ = 1/(1 − ζ₃) + Dᵢⱼ·3ζ₂/(1 − ζ₃)² + Dᵢⱼ²·2ζ₂²/(1 − ζ₃)³,  Dᵢⱼ = dᵢdⱼ/(dᵢ + dⱼ),
//     a_hc = m̄·a_hs − Σxᵢ(mᵢ − 1)·ln gᵢᵢ,  m̄ = Σxᵢmᵢ,
//     a_disp = −2πρ·I₁·m²εσ³ − πρ·m̄·C₁·I₂·m²ε²σ³,
//     m²εᵏσ³ = ΣΣxᵢxⱼmᵢmⱼ(εᵢⱼ/kT)ᵏσᵢⱼ³,  σᵢⱼ = (σᵢ + σⱼ)/2,  εᵢⱼ = √(εᵢεⱼ)(1 − kᵢⱼ),
//     I₁ = Σaₖ(m̄)ηᵏ, I₂ = Σbₖ(m̄)ηᵏ (k = 0 … 6), aₖ(m̄) = a₀ₖ + (m̄ − 1)/m̄·a₁ₖ + (m̄ − 1)(m̄ − 2)/m̄²·a₂ₖ,
//     C₁ = 1/(1 + m̄(8η − 2η²)/(1 − η)⁴ + (1 − m̄)(20η − 27η² + 12η³ − 2η⁴)/((1 − η)(2 − η))²),
//
// and the association strengths Δᵢⱼ = gᵢⱼ·σᵢⱼ³κᵢⱼ(exp(εᴬᴮᵢⱼ/kT) − 1)·N_A
// with Wolbach and Sandler's rules, εᴬᴮᵢⱼ = (εᴬᴮᵢ + εᴬᴮⱼ)/2 and κᵢⱼ =
// √(κᵢκⱼ)(2√(σᵢσⱼ)/(σᵢ + σⱼ))³: association.v's CR-1 on the size
// σᵢⱼ³(2√(σᵢσⱼ)/(σᵢ + σⱼ))³ = (σᵢσⱼ)^(3/2).
//
// Every derivative is exact, on hyper-duals (hd.v), as for CPA.
pub struct PcSaft {
pub:
	comps []PcSaftComponent
mut:
	assoc Association
	kij   []Param // nc×nc, on εᵢⱼ
	size  []f64   // N_A(σᵢσⱼ)^(3/2), m³/mol
}

// PcSaftComponent is a compound's PC-SAFT parameters: segments m, segment
// diameter σ (Å), dispersion energy ε/k (K), and its association, ε as
// εᴬᴮ/k (K) and β as κᴬᴮ. Tc is the compound's own, for D6's floor.
pub struct PcSaftComponent {
pub:
	comp  thermo.Component
	m     f64
	sigma f64 // Å
	eps   f64 // ε/k, K
	assoc AssocComponent
}

// PcSaftPair is a kᵢⱼ on the dispersion energy, which may depend on T (D9).
pub struct PcSaftPair {
pub:
	i int
	j int
	k Param
}

// avogadro is N_A, the SI's exact value (mol⁻¹).
const avogadro = 6.02214076e23

// The universal constants of Gross and Sadowski 2001, Table 1: a₀ₖ, a₁ₖ,
// a₂ₖ and b₀ₖ, b₁ₖ, b₂ₖ for k = 0 … 6.
const pcsaft_a = [
	[0.9105631445, -0.3084016918, -0.0906148351],
	[0.6361281449, 0.1860531159, 0.4527842806],
	[2.6861347891, -2.5030047259, 0.5962700728],
	[-26.547362491, 21.419793629, -1.7241829131],
	[97.759208784, -65.255885330, -4.1302112531],
	[-159.59154087, 83.318680481, 13.776631870],
	[91.297774084, -33.746922930, -8.6728470368],
]
const pcsaft_b = [
	[0.7240946941, -0.5755498075, 0.0976883116],
	[2.2382791861, 0.6995095521, -0.2557574982],
	[-4.0025849485, 3.8925673390, -9.1558561530],
	[-21.003576815, -17.215471648, 20.642075974],
	[26.855641363, 192.67226447, -38.804430052],
	[206.55133841, -161.82646165, 93.626774077],
	[-355.60235612, -165.20769346, -29.666905585],
]

// pcsaft is the model over comps, with kᵢⱼ by pairs (0 where none is
// given), and cross pairs for solvation (D4) or fitted cross association.
pub fn pcsaft(comps []PcSaftComponent, pairs []PcSaftPair, cross []CrossPair) !PcSaft {
	nc := comps.len
	if nc == 0 {
		return refuse('PC-SAFT', 'it needs at least one component')
	}
	for i, c in comps {
		for v in [c.m, c.sigma, c.eps] {
			if !(v > 0.0) || !math.is_finite(v) {
				return refuse('PC-SAFT', '${c.comp.name} (component ${i}) needs a positive, finite m, σ and ε/k, not ${c.m}, ${c.sigma} Å and ${c.eps} K')
			}
		}
		if !(c.comp.tc > 0.0) || !math.is_finite(c.comp.tc) {
			return refuse('PC-SAFT', '${c.comp.name} (component ${i}) needs a positive Tc, not ${c.comp.tc} K')
		}
	}
	mut kij := []Param{len: nc * nc, init: constant(0.0)}
	mut given := []bool{len: nc * nc}
	for p in pairs {
		if p.i < 0 || p.j < 0 || p.i >= nc || p.j >= nc || p.i == p.j {
			return refuse('PC-SAFT', 'a kᵢⱼ names components ${p.i} and ${p.j}, of ${nc}: it needs two different ones')
		}
		if given[p.i * nc + p.j] {
			return refuse('PC-SAFT', '${comps[p.i].comp.name} and ${comps[p.j].comp.name} have two kᵢⱼ')
		}
		given[p.i * nc + p.j] = true
		given[p.j * nc + p.i] = true
		kij[p.i * nc + p.j] = p.k
		kij[p.j * nc + p.i] = p.k
	}
	return PcSaft{
		comps: comps
		assoc: association(comps.map(it.assoc), .cr1, cross)!
		kij:   kij
		size:  []f64{len: nc * nc, init: avogadro * 1e-30 * math.pow(comps[index / nc].sigma * comps[index % nc].sigma,
			1.5)}
	}
}

// components implements thermo.Model.
pub fn (m &PcSaft) components() []thermo.Component {
	return m.comps.map(it.comp)
}

// close_packing is π/(3√2), the densest packing of spheres.
const close_packing = math.pi / (3.0 * math.sqrt2)

// min_volume implements thermo.Model: the volume at which η would be close
// packing with σ in place of the diameter d (D7; d < σ, so the model's own
// η stays below it there and F is finite).
pub fn (m &PcSaft) min_volume(n []f64) f64 {
	mut s := 0.0
	for i, x in n {
		c := m.comps[i]
		s += x * c.m * c.sigma * c.sigma * c.sigma
	}
	return math.pi / 6.0 * avogadro * 1e-30 * s / close_packing
}

// pcsaft_tr_floor is D6's floor: no state below this fraction of the
// mixture's mole-fraction mean Tc. spike/m12/pcsaft_floor.v scans every
// compound reflux will carry (Gross and Sadowski's 90, Esper et al.'s 266
// more; 276,612 states from 0.20 Tc by 0.01): the solvers miss the stable
// root at 0.33 Tc at most (nitric acid; 0.31 for six more), and from 0.30
// every state has a root. 0.35 leaves a step above the worst. It costs the
// liquid near the triple point of a few light compounds (propane's is at
// 0.23 Tc), which the fits didn't reach either.
pub const pcsaft_tr_floor = 0.35

// branches implements thermo.Branches: no split, and no state below D6's
// floor.
pub fn (m &PcSaft) branches(t f64, n []f64) thermo.BranchLimits {
	mut nt := 0.0
	mut tcm := 0.0
	for i, x in n {
		nt += x
		tcm += x * m.comps[i].comp.tc
	}
	return thermo.BranchLimits{
		no_state: !(t >= pcsaft_tr_floor * tcm / nt)
	}
}

// PcSaftTerms are what the association needs from the rest: the diameters
// and ζ₂, ζ₃ for gᵢⱼ.
struct PcSaftTerms {
	f  Hd
	d  []Hd
	z2 Hd
	z3 Hd
}

// physical is N(a_hc + a_disp) on hyper-duals, with what gᵢⱼ needs.
fn (m &PcSaft) physical(t Hd, v Hd, n []Hd) PcSaftTerms {
	nc := n.len
	mut nt := hd(0.0)
	for x in n {
		nt = nt + x
	}
	ti := t.inv()
	mut d := []Hd{len: nc}
	for i, c in m.comps {
		d[i] = ti.scale(-3.0 * c.eps).exp().scale(-0.12).add(1.0).scale(c.sigma)
	}
	// ζₖ = (π/6)(N_A·1e-30/V)·Σnᵢmᵢdᵢᵏ: per V, not per N, so x isn't formed.
	pre := v.inv().scale(math.pi / 6.0 * avogadro * 1e-30)
	mut s := []Hd{len: 4, init: hd(0.0)}
	mut mbar := hd(0.0) // Σnᵢmᵢ, then over N
	for i, c in m.comps {
		mut dk := hd(1.0)
		for k in 0 .. 4 {
			s[k] = s[k] + n[i].scale(c.m) * dk
			dk = dk * d[i]
		}
		mbar = mbar + n[i].scale(c.m)
	}
	mbar = mbar / nt
	z0 := pre * s[0]
	z1 := pre * s[1]
	z2 := pre * s[2]
	z3 := pre * s[3]
	om := z3.neg().add(1.0) // 1 − ζ₃
	z2c := z2 * z2 * z2
	ahs := ((z1 * z2).scale(3.0) / om + z2c / (z3 * om * om) + (z2c / (z3 * z3) - z0) * om.log()) / z0
	mut fhc := (nt * mbar * ahs)
	for i, c in m.comps {
		if c.m != 1.0 {
			dii := d[i].scale(0.5)
			g := om.inv() + dii * z2.scale(3.0) / (om * om) + dii * dii * z2 * z2.scale(2.0) / (om * om * om)
			fhc = fhc - n[i].scale(c.m - 1.0) * g.log()
		}
	}
	// Dispersion. ρ = N·N_A·1e-30/V and m²εᵏσ³ sums xᵢxⱼ, so N·ρ·m²εᵏσ³ is
	// (N_A·1e-30/V)·ΣΣnᵢnⱼ…: the sums over nᵢnⱼ, with nothing over N.
	pf := z3
	m1 := mbar.add(-1.0) / mbar
	m2 := m1 * mbar.add(-2.0) / mbar
	mut i1 := hd(0.0)
	mut i2 := hd(0.0)
	mut ek := hd(1.0)
	for k in 0 .. 7 {
		ca := m1.scale(pcsaft_a[k][1]) + m2.scale(pcsaft_a[k][2])
		cb := m1.scale(pcsaft_b[k][1]) + m2.scale(pcsaft_b[k][2])
		i1 = i1 + ca.add(pcsaft_a[k][0]) * ek
		i2 = i2 + cb.add(pcsaft_b[k][0]) * ek
		ek = ek * pf
	}
	mut s1 := hd(0.0)
	mut s2 := hd(0.0)
	for i, ci in m.comps {
		for j, cj in m.comps {
			kp := m.kij[i * nc + j]
			kj := if kp.is_constant() { hd(kp.c) } else { jet_hd(kp.at(t.re), t) }
			e := kj.neg().add(1.0).scale(math.sqrt(ci.eps * cj.eps)) * ti
			sij := 0.5 * (ci.sigma + cj.sigma)
			w := n[i] * n[j] * e.scale(ci.m * cj.m * sij * sij * sij)
			s1 = s1 + w
			s2 = s2 + w * e
		}
	}
	e2 := pf * pf
	om2 := pf.neg().add(2.0)
	c1 := ((pf.scale(8.0) - e2.scale(2.0)) * mbar / (om * om * om * om) +
		(pf.scale(20.0) - e2.scale(27.0) + e2 * pf.scale(12.0) - e2 * e2.scale(2.0)) * mbar.neg().add(1.0) / (om * om2 * om * om2)).add(1.0).inv()
	rv := v.inv().scale(avogadro * 1e-30) // ρ/N
	fdisp := (rv * i1 * s1).scale(-2.0 * math.pi) - (rv * mbar * c1 * i2 * s2).scale(math.pi)
	return PcSaftTerms{
		f:  fhc + fdisp
		d:  d
		z2: z2
		z3: z3
	}
}

// delta is Δᵢⱼ = gᵢⱼ·Kᵢⱼ on hyper-duals.
fn (m &PcSaft) delta(t Hd, ph PcSaftTerms) []Hd {
	nc := m.comps.len
	mut k := m.assoc.strengths(t, m.size)
	om := ph.z3.neg().add(1.0)
	for i in 0 .. nc {
		for j in 0 .. nc {
			if k[i * nc + j].re == 0.0 {
				continue
			}
			dij := ph.d[i] * ph.d[j] / (ph.d[i] + ph.d[j])
			g := om.inv() + dij * ph.z2.scale(3.0) / (om * om) + dij * dij * ph.z2 * ph.z2.scale(2.0) / (om * om * om)
			k[i * nc + j] = k[i * nc + j] * g
		}
	}
	return k
}

// PcSaftAt is the model at one (T, V, n)'s real parts, its fractions solved.
struct PcSaftAt {
	m  &PcSaft
	x  []f64
	ok bool
}

fn (m &PcSaft) prepare(t f64, v f64, n []f64) PcSaftAt {
	if !m.assoc.associates() {
		return PcSaftAt{m, []f64{}, true}
	}
	ph := m.physical(hd(t), hd(v), n.map(hd(it)))
	d := m.delta(hd(t), ph).map(it.re)
	x := m.assoc.solve(v, n, d) or { return PcSaftAt{m, []f64{}, false} }
	return PcSaftAt{m, x, true}
}

fn (w PcSaftAt) f_hd(t Hd, v Hd, n []Hd) Hd {
	if !w.ok {
		return hd_nan()
	}
	ph := w.m.physical(t, v, n)
	if w.x.len == 0 {
		return ph.f
	}
	fa := w.m.assoc.energy(v, n, w.m.delta(t, ph), w.x) or { return hd_nan() }
	return ph.f + fa
}

// residual implements thermo.Model.
pub fn (m &PcSaft) residual(t f64, v f64, n []f64) thermo.Residual {
	return residual_of(m.prepare(t, v, n), t, v, n)
}

// residual2 implements thermo.Model.
pub fn (m &PcSaft) residual2(t f64, v f64, n []f64) thermo.Residual2 {
	return residual2_of(m.prepare(t, v, n), t, v, n)
}

struct PcSaftVolume {
	m &PcSaft
	t f64
	n []f64
}

// volume_function implements thermo.Model.
pub fn (m &PcSaft) volume_function(t f64, n []f64) thermo.VolumeFunction {
	return PcSaftVolume{m, t, n}
}

fn (c PcSaftVolume) at(v f64) thermo.VolumeDerivs {
	return volume_derivs_of(c.m.prepare(c.t, v, c.n), c.t, v, c.n)
}

fn (c PcSaftVolume) residual(v f64) thermo.Residual {
	return c.m.residual(c.t, v, c.n)
}
