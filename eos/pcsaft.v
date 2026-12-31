module eos

import math
import numeric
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
// What depends on T and n alone is computed once (SaftMix), F's V-derivatives come from it
// in 1/V, and its gradient in T and n is by hand (saft_gradient), written once for numbers
// and for jets, whose sweeps are the second derivatives (M16's D3).
pub struct PcSaft {
pub:
	comps []PcSaftComponent
mut:
	assoc Association
	kij   []Param // nc×nc, on εᵢⱼ
	size  []f64   // N_A(σᵢσⱼ)^(3/2), m³/mol
	eij   []f64   // √(εᵢεⱼ), K, times 1 − kᵢⱼ where that's a number
	mms   []f64   // mᵢmⱼσᵢⱼ³, Å³
	moves []bool  // whether kᵢⱼ depends on T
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
	[0.9105631445, -0.3084016918, -0.0906148351]!,
	[0.6361281449, 0.1860531159, 0.4527842806]!,
	[2.6861347891, -2.5030047259, 0.5962700728]!,
	[-26.547362491, 21.419793629, -1.7241829131]!,
	[97.759208784, -65.255885330, -4.1302112531]!,
	[-159.59154087, 83.318680481, 13.776631870]!,
	[91.297774084, -33.746922930, -8.6728470368]!,
]!
const pcsaft_b = [
	[0.7240946941, -0.5755498075, 0.0976883116]!,
	[2.2382791861, 0.6995095521, -0.2557574982]!,
	[-4.0025849485, 3.8925673390, -9.1558561530]!,
	[-21.003576815, -17.215471648, 20.642075974]!,
	[26.855641363, 192.67226447, -38.804430052]!,
	[206.55133841, -161.82646165, 93.626774077]!,
	[-355.60235612, -165.20769346, -29.666905585]!,
]!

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
		eij:   []f64{len: nc * nc, init: math.sqrt(comps[index / nc].eps * comps[index % nc].eps) * if kij[index].is_constant() {
			1.0 - kij[index].c
		} else {
			1.0
		}}
		moves: []bool{len: nc * nc, init: !kij[index].is_constant()}
		mms:   []f64{len: nc * nc, init: comps[index / nc].m * comps[index % nc].m * math.pow(0.5 * (comps[index / nc].sigma +
			comps[index % nc].sigma), 3)}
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

const saft_c = math.pi / 6.0 * avogadro * 1e-30 // ζₖ is this over V of Σnᵢmᵢdᵢᵏ
const saft_r = avogadro * 1e-30 // ρ is this over V of N

// SaftMix is what PC-SAFT needs of T and n alone: the diameters, the sums ζₖ and m²εᵏσ³
// are made of, and the association strengths, with what their T-derivatives need.
struct SaftMix[N] {
mut:
	t    N
	nt   N // N = Σnᵢ
	mbar N // m̄
	s0   N // Σnᵢmᵢdᵢᵏ
	s1   N
	s2   N
	s3   N
	w1   N // ΣΣnᵢnⱼmᵢmⱼσᵢⱼ³·(εᵢⱼ/kT), and w2 with its square
	w2   N
	w1_t N
	w2_t N
	d    []N // dᵢ, Å
	d_t  []N
	y1   []N // ½·∂w1/∂nᵢ
	y2   []N
	k    []N // Kᵢⱼ, nc×nc, where they associate
	k_t  []N
}

fn saft_mix[N](m &PcSaft, t N, n []N) SaftMix[N] {
	nc := n.len
	ti := lift[N](1.0) / t
	mut q := SaftMix[N]{
		t:   t
		d:   []N{len: nc}
		d_t: []N{len: nc}
		y1:  []N{len: nc}
		y2:  []N{len: nc}
	}
	for i in 0 .. n.len {
		c := &m.comps[i]
		// dᵢ = σᵢ(1 − 0.12·exp(−3εᵢ/T)), dᵢ′ = (dᵢ − σᵢ)·3εᵢ/T²
		less := times[N](nexp[N](times[N](ti, -3.0 * c.eps)), -0.12 * c.sigma)
		d := plus[N](less, c.sigma)
		q.d[i] = d
		q.d_t[i] = times[N](less * ti * ti, 3.0 * c.eps)
		nm := times[N](n[i], c.m)
		q.nt = q.nt + n[i]
		q.s0 = q.s0 + nm
		q.s1 = q.s1 + nm * d
		q.s2 = q.s2 + nm * d * d
		q.s3 = q.s3 + nm * d * d * d
	}
	q.mbar = q.s0 / q.nt
	for i in 0 .. nc {
		mut y1, mut y2, mut y1_t, mut y2_t := lift[N](0.0), lift[N](0.0), lift[N](0.0), lift[N](0.0)
		for j in 0 .. nc {
			ij := i * nc + j
			w := times[N](n[j], m.mms[ij])
			mut e := times[N](ti, m.eij[ij]) // εᵢⱼ/kT
			if m.moves[ij] {
				k, k_t := param_at[N](&m.kij[ij], t)
				// Its slope beyond −e/T, which every pair has and w1_t is given below.
				e_t := times[N](e * k_t, -1.0)
				e = e * plus[N](times[N](k, -1.0), 1.0)
				y1_t = y1_t + w * e_t
				y2_t = y2_t + times[N](w * e * e_t, 2.0)
			}
			y1 = y1 + w * e
			y2 = y2 + w * e * e
		}
		q.y1[i] = y1
		q.y2[i] = y2
		q.w1 = q.w1 + n[i] * y1
		q.w2 = q.w2 + n[i] * y2
		q.w1_t = q.w1_t + n[i] * y1_t
		q.w2_t = q.w2_t + n[i] * y2_t
	}
	q.w1_t = q.w1_t - q.w1 * ti
	q.w2_t = q.w2_t - times[N](q.w2 * ti, 2.0)
	if m.assoc.associates() {
		q.k = []N{len: nc * nc}
		q.k_t = []N{len: nc * nc}
		strengths_at[N](&m.assoc, t, m.size, mut q.k, mut q.k_t)
	}
	return q
}

// saft_gradient is ∂F/∂T, with ∂F/∂nᵢ into f_n, at u = 1/V and the fractions x: F's parts
// in ζ₀ to ζ₃ and m̄ first (g0 to g3 and gm), then each of those in T and nᵢ. X is held fixed,
// ∂Q/∂X being zero, and the parts of Q in nᵢ alone come to mᵍ·ln Xᵍ by the mass action law.
// Every array is as long as n, which saft_mix read through.
@[direct_array_access]
fn saft_gradient[N](m &PcSaft, q &SaftMix[N], u N, n []N, x []N, mut f_n []N) N {
	one := lift[N](1.0)
	pre := times[N](u, saft_c)
	z0, z1, z2, z3 := pre * q.s0, pre * q.s1, pre * q.s2, pre * q.s3
	o := one / plus[N](times[N](z3, -1.0), 1.0) // 1/(1 − ζ₃)
	lo := times[N](nlog[N](o), -1.0) // ln(1 − ζ₃)
	o2 := o * o
	r := z2 / z3
	r2 := r * r
	v := one / pre // N·m̄/ζ₀
	// The hard spheres, N·m̄·a_hs.
	mut g0 := times[N](v * lo, -1.0)
	mut g1 := times[N](v * z2 * o, 3.0)
	mut g2 := times[N](v * (z1 * o + r * (z2 * o2 + r * lo)), 3.0)
	mut g3 := v * (times[N](z1 * z2 * o2, 3.0) + r2 * z2 * o2 * plus[N](times[N](o * z3, 2.0), -1.0) - times[N](r2 * r * lo, 2.0) - (r2 * z2 - z0) * o)
	// Dispersion: I₁ and I₂ by Horner's rule, with their slopes in η and in m̄.
	mi := one / q.mbar
	m1 := plus[N](times[N](mi, -1.0), 1.0)
	m2 := m1 * plus[N](times[N](mi, -2.0), 1.0)
	m1_m := mi * mi
	m2_m := m1_m * plus[N](times[N](mi, -4.0), 3.0)
	mut i1, mut i1_e, mut i1_m := lift[N](0.0), lift[N](0.0), lift[N](0.0)
	mut i2, mut i2_e, mut i2_m := lift[N](0.0), lift[N](0.0), lift[N](0.0)
	for k := 6; k >= 0; k-- {
		a, b := pcsaft_a[k], pcsaft_b[k]
		i1_e = i1_e * z3 + i1
		i2_e = i2_e * z3 + i2
		i1 = i1 * z3 + plus[N](times[N](m1, a[1]) + times[N](m2, a[2]), a[0])
		i2 = i2 * z3 + plus[N](times[N](m1, b[1]) + times[N](m2, b[2]), b[0])
		i1_m = i1_m * z3 + times[N](m1_m, a[1]) + times[N](m2_m, a[2])
		i2_m = i2_m * z3 + times[N](m1_m, b[1]) + times[N](m2_m, b[2])
	}
	t2 := one / plus[N](times[N](z3, -1.0), 2.0) // 1/(2 − η)
	o4 := o2 * o2
	ot := o2 * t2 * t2
	pa := z3 * plus[N](times[N](z3, -2.0), 8.0) * o4
	pb := z3 * plus[N](z3 * plus[N](z3 * plus[N](times[N](z3, -2.0), 12.0), -27.0), 20.0) * ot
	pa_e := plus[N](times[N](z3, -4.0), 8.0) * o4 + times[N](pa * o, 4.0)
	pb_e := plus[N](z3 * plus[N](z3 * plus[N](times[N](z3, -8.0), 36.0), -54.0), 20.0) * ot + times[N](pb * (o + t2), 2.0)
	less := plus[N](times[N](q.mbar, -1.0), 1.0) // 1 − m̄
	c1 := one / plus[N](q.mbar * pa + less * pb, 1.0)
	c1c := times[N](c1 * c1, -1.0)
	c1_e := c1c * (q.mbar * pa_e + less * pb_e)
	c1_m := c1c * (pa - pb)
	k1 := times[N](u, -2.0 * math.pi * saft_r)
	k2 := times[N](u, -math.pi * saft_r)
	k2w := k2 * q.w2
	f_w1 := k1 * i1
	f_w2 := k2 * q.mbar * c1 * i2
	g3 = g3 + k1 * q.w1 * i1_e + k2w * q.mbar * (c1_e * i2 + c1 * i2_e)
	gm := (k1 * q.w1 * i1_m + k2w * (c1 * i2 + q.mbar * (c1_m * i2 + c1 * i2_m))) / q.nt
	mut f_t := f_w1 * q.w1_t + f_w2 * q.w2_t
	// The chains, −Σnᵢ(mᵢ − 1)·ln gᵢᵢ, gᵢᵢ at h = dᵢ/2.
	for i in 0 .. n.len {
		c := &m.comps[i]
		f_n[i] = lift[N](0.0)
		if c.m != 1.0 {
			h := times[N](q.d[i], 0.5)
			k := contact[N](h, z2, o)
			w := times[N](n[i], 1.0 - c.m) / k.g
			g2 = g2 + w * k.g_h * h
			g3 = g3 + w * k.g_3
			f_t = f_t + times[N](w * k.g_h * z2 * q.d_t[i], 0.5)
			f_n[i] = times[N](nlog[N](k.g), 1.0 - c.m)
		}
	}
	// Association, −½·ΣΣnᵍmᵍXᵍ·nʰmʰXʰ·δᵍʰ at fixed X, gᵢⱼ at h = dᵢdⱼ/(dᵢ + dⱼ).
	for l in m.assoc.links {
		ij := l.i * n.len + l.j
		di, dj := q.d[l.i], q.d[l.j]
		s := one / (di + dj)
		k := contact[N](di * dj * s, z2, o)
		w := times[N](u * n[l.i] * n[l.j] * x[l.g] * x[l.h], -l.half * m.assoc.groups[l.g].m * m.assoc.groups[l.h].m)
		wk := w * q.k[ij]
		g2 = g2 + wk * k.g_h * di * dj * s
		g3 = g3 + wk * k.g_3
		f_t = f_t + w * k.g * q.k_t[ij] + wk * k.g_h * z2 * s * s * (dj * dj * q.d_t[l.i] + di * di * q.d_t[l.j])
	}
	// x is empty where nothing bonds, though a compound of acceptors alone has its sites.
	for g, xg in x {
		gr := m.assoc.groups[g]
		f_n[gr.comp] = f_n[gr.comp] + times[N](nlog[N](xg), gr.m)
	}
	for i in 0 .. n.len {
		c := &m.comps[i]
		d := q.d[i]
		mz := times[N](pre, c.m)
		f_n[i] = f_n[i] + mz * (g0 + d * (g1 + d * (g2 + d * g3))) + gm * plus[N](times[N](q.mbar, -1.0), c.m) + times[N](f_w1 * q.y1[i] + f_w2 * q.y2[i], 2.0)
		f_t = f_t + n[i] * mz * q.d_t[i] * (g1 + d * (times[N](g2, 2.0) + times[N](d * g3, 3.0)))
	}
	return f_t
}

// Contact is the hard spheres' contact value at h = dᵢdⱼ/(dᵢ + dⱼ),
//
//     g = o·(1 + 3x + 2x²),   x = h·ζ₂·o,   o = 1/(1 − ζ₃),
//
// with its slopes: ∂g/∂ζ₂ = g_h·h, ∂g/∂h = g_h·ζ₂ and ∂g/∂ζ₃ = g_3.
struct Contact[N] {
	g   N
	g_h N
	g_3 N
}

@[inline]
fn contact[N](h N, z2 N, o N) Contact[N] {
	x := h * z2 * o
	x2 := x * x
	o2 := o * o
	return Contact[N]{
		g:   o * plus[N](times[N](x, 3.0) + times[N](x2, 2.0), 1.0)
		g_h: o2 * plus[N](times[N](x, 4.0), 3.0)
		g_3: o2 * plus[N](times[N](x + x2, 6.0), 1.0)
	}
}

// SaftVolume is F at fixed T and n as a function of V: SaftMix, I₁'s and I₂'s coefficients
// at m̄, and the association's fractions, kept from one volume to the next.
struct SaftVolume {
	m &PcSaft
	n []f64
	q SaftMix[f64]
	a [7]f64
	b [7]f64
mut:
	bond &Bonded = unsafe { nil }
}

fn (m &PcSaft) at_tn(t f64, n []f64) &SaftVolume {
	q := saft_mix[f64](m, t, n)
	m1 := (q.mbar - 1.0) / q.mbar
	m2 := m1 * (q.mbar - 2.0) / q.mbar
	mut a, mut b := [7]f64{}, [7]f64{}
	for k in 0 .. 7 {
		a[k] = pcsaft_a[k][0] + m1 * pcsaft_a[k][1] + m2 * pcsaft_a[k][2]
		b[k] = pcsaft_b[k][0] + m1 * pcsaft_b[k][1] + m2 * pcsaft_b[k][2]
	}
	return &SaftVolume{
		m:    m
		n:    n
		q:    q
		a:    a
		b:    b
		bond: if m.assoc.associates() { m.assoc.bonded(n) } else { &Bonded(unsafe { nil }) }
	}
}

// volume_function implements thermo.Model.
pub fn (m &PcSaft) volume_function(t f64, n []f64) thermo.VolumeFunction {
	return m.at_tn(t, n)
}

// at is F, F_V and F_VV, by F's derivatives in u = 1/V, which every ζₖ is proportional to.
fn (c &SaftVolume) at(v f64) thermo.VolumeDerivs {
	u := 1.0 / v
	f := c.along_u(u)
	return thermo.VolumeDerivs{
		f:    f.v
		f_v:  -f.d * u * u
		f_vv: u * u * u * (2.0 * f.d + u * f.dd)
	}
}

// Every array here is as long as n, which saft_mix read through.
@[direct_array_access]
fn (c &SaftVolume) along_u(u f64) numeric.Jet {
	q := &c.q
	z1, z2, z3 := saft_c * q.s1, saft_c * q.s2, saft_c * q.s3 // each over u
	x := numeric.along(u)
	e := numeric.Jet{z3 * u, z3, 0.0}
	o := over(numeric.Jet{1.0 - e.v, -z3, 0.0})
	o2 := o * o
	lo := o.log().neg()
	// The hard spheres: V·saft_c⁻¹·(…), each term with one u divided out.
	k := z2 * z2 * z2 / z3
	mut f := times(x * o, 3.0 * z1 * z2) + times(x * o2, k) + times(lo, k / z3 - saft_c * q.s0)
	f = times(f, 1.0 / saft_c)
	z2u := numeric.Jet{z2 * u, z2, 0.0}
	zo := z2u * o
	for i in 0 .. c.n.len {
		co := &c.m.comps[i]
		if co.m != 1.0 {
			f = f + times(contact_along(0.5 * q.d[i], zo, o).log(), c.n[i] * (1.0 - co.m))
		}
	}
	// Dispersion: polynomials in η by Horner's rule, with two derivatives.
	mut p0, mut p1, mut p2 := 0.0, 0.0, 0.0
	mut q0, mut q1, mut q2 := 0.0, 0.0, 0.0
	for j := 6; j >= 0; j-- {
		p2 = p2 * e.v + 2.0 * p1
		p1 = p1 * e.v + p0
		p0 = p0 * e.v + c.a[j]
		q2 = q2 * e.v + 2.0 * q1
		q1 = q1 * e.v + q0
		q0 = q0 * e.v + c.b[j]
	}
	i1 := numeric.Jet{p0, p1 * z3, p2 * z3 * z3}
	i2 := numeric.Jet{q0, q1 * z3, q2 * z3 * z3}
	t2 := over(numeric.Jet{2.0 - e.v, -z3, 0.0})
	ot := o * t2
	y := e.v
	pa := numeric.Jet{y * (8.0 - 2.0 * y), (8.0 - 4.0 * y) * z3, -4.0 * z3 * z3}
	pb := numeric.Jet{y * (20.0 + y * (-27.0 + y * (12.0 - 2.0 * y))), (20.0 + y * (-54.0 +
		y * (36.0 - 8.0 * y))) * z3, (-54.0 + y * (72.0 - 24.0 * y)) * z3 * z3}
	c1 := over(plus(times(pa * o2 * o2, q.mbar) + times(pb * ot * ot, 1.0 - q.mbar), 1.0))
	f = f + times(x * i1, -2.0 * math.pi * saft_r * q.w1) + times(x * c1 * i2, -math.pi * saft_r * q.mbar * q.w2)
	if c.m.assoc.links.len == 0 {
		return f
	}
	mut b := unsafe { c.bond }
	for l in c.m.assoc.links {
		h := q.d[l.i] * q.d[l.j] / (q.d[l.i] + q.d[l.j])
		b.put(l.g, l.h, times(x * contact_along(h, zo, o), q.k[l.i * c.n.len + l.j]))
	}
	return f + (b.along_u() or { nan_jet() })
}

// contact_along is the contact value along u, zo being ζ₂/(1 − ζ₃).
@[inline]
fn contact_along(h f64, zo numeric.Jet, o numeric.Jet) numeric.Jet {
	x := times(zo, h)
	return o * plus(times(x, 3.0) + times(x * x, 2.0), 1.0)
}

fn (c &SaftVolume) residual(v f64) thermo.Residual {
	d := c.at(v)
	mut f_n := []f64{len: c.n.len, init: d.f}
	mut f_t := d.f // NaN where X wasn't found
	if !math.is_nan(d.f) {
		x := if c.m.assoc.links.len > 0 { c.bond.x } else { []f64{} }
		f_t = saft_gradient[f64](c.m, &c.q, 1.0 / v, c.n, x, mut f_n)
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
pub fn (m &PcSaft) residual(t f64, v f64, n []f64) thermo.Residual {
	return m.at_tn(t, n).residual(v)
}

// residual2 implements thermo.Model.
pub fn (m &PcSaft) residual2(t f64, v f64, n []f64) thermo.Residual2 {
	c := m.at_tn(t, n)
	return sweeps(c, c.residual(v), t, v, n)
}

// gradient_along implements Gradient.
fn (c &SaftVolume) gradient_along(t numeric.Jet, u numeric.Jet, n []numeric.Jet, mut f_n []numeric.Jet) numeric.Jet {
	q := saft_mix[numeric.Jet](c.m, t, n)
	links := c.m.assoc.links
	mut x := []numeric.Jet{}
	if links.len > 0 {
		pre := times(u, saft_c)
		z2 := pre * q.s2
		o := over(plus(times(pre * q.s3, -1.0), 1.0))
		mut d := []numeric.Jet{cap: links.len}
		for l in links {
			h := q.d[l.i] * q.d[l.j] / (q.d[l.i] + q.d[l.j])
			d << u * contact[numeric.Jet](h, z2, o).g * q.k[l.i * n.len + l.j]
		}
		x = c.bond.moved(links, c.m.assoc.amounts(n), d)
	}
	return saft_gradient[numeric.Jet](c.m, &q, u, n, x, mut f_n)
}
