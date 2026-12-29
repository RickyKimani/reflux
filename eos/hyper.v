module eos

import math
import numeric
import thermo

// The second opinion on every derivative here (M16's D3): CPA's, PC-SAFT's and the
// association's F written out on hyper-duals (hd.v), which M12's models ran on. F alone is
// written, and each derivative is a sweep of it (residual_of, residual2_of), so nothing here
// was differentiated by hand. The tests hold the models to it; no model uses it, being
// some ten times slower.

// second_opinion is residual2's numbers from F alone.
pub fn (m &PcSaft) second_opinion(t f64, v f64, n []f64) thermo.Residual2 {
	return residual2_of(m.prepare(t, v, n), t, v, n)
}

// second_opinion is residual2's numbers from F alone.
pub fn (m &Cpa) second_opinion(t f64, v f64, n []f64) thermo.Residual2 {
	return residual2_of(m.prepare(t, v, n), t, v, n)
}

// strengths is Kᵢⱼ(T), nc×nc, the association strength without the
// model's contact value, on hyper-duals in T: size is sᵢⱼ, nc×nc, the
// model's own (CPA's bᵢⱼ, PC-SAFT's σᵢⱼ³), in m³/mol.
pub fn (a &Association) strengths(t Hd, size []f64) []Hd {
	nc := a.comps.len
	mut k := []Hd{len: nc * nc}
	for i in 0 .. nc {
		for j in i .. nc {
			if !a.active[i * nc + j] {
				continue
			}
			mut kij := hd(0.0)
			p := a.pair[i * nc + j]
			if p >= 0 {
				eps := jet_hd(a.pairs[p].eps.at(t.re), t)
				beta := jet_hd(a.pairs[p].beta.at(t.re), t)
				kij = beta * ((eps / t).exp().add(-1.0)).scale(size[i * nc + j])
			} else if a.rule == .ecr {
				ki := (t.inv().scale(a.comps[i].eps).exp().add(-1.0)).scale(size[i * nc + i] * a.comps[i].beta)
				kj := (t.inv().scale(a.comps[j].eps).exp().add(-1.0)).scale(size[j * nc + j] * a.comps[j].beta)
				kij = (ki * kj).sqrt()
			} else {
				eps := 0.5 * (a.comps[i].eps + a.comps[j].eps)
				beta := math.sqrt(a.comps[i].beta * a.comps[j].beta)
				kij = (t.inv().scale(eps).exp().add(-1.0)).scale(size[i * nc + j] * beta)
			}
			k[i * nc + j] = kij
			k[j * nc + i] = kij
		}
	}
	return k
}

// energy is Aᵃˢˢᵒᶜ/RT on hyper-duals at x, solve's answer at the real
// parts of v, n and delta: X's first derivatives along ε₁ and ε₂ by one
// factorisation of Q_XX, then Q, exact to second order (see Association).
pub fn (a &Association) energy(v Hd, n []Hd, delta []Hd, x []f64) !Hd {
	ng := a.groups.len
	nc := a.comps.len
	mut act := []int{}
	for g, gr in a.groups {
		if n[gr.comp].re * gr.m > 0.0 {
			act << g
		}
	}
	na := act.len
	mut xh := []Hd{len: ng, init: hd(x[index])}
	if na > 0 {
		vi := v.inv()
		mut hess := []f64{len: na * na}
		mut d1 := []f64{len: na}
		mut d2 := []f64{len: na}
		for r, g in act {
			gr := a.groups[g]
			wg := n[gr.comp].scale(gr.m)
			// Every group counts in Q_Xθ, an absent one too: its weight is 0
			// but its derivative along its own nₖ isn't.
			mut s := hd(0.0)
			for h, hr in a.groups {
				if a.bonds[g * ng + h] {
					s = s + n[hr.comp].scale(hr.m * x[h]) * delta[gr.comp * nc + hr.comp]
				}
			}
			// Q_XX scaled by X on both sides, as in solve.
			for c, h in act {
				hr := a.groups[h]
				if a.bonds[g * ng + h] {
					hess[r * na + c] = -wg.re * n[hr.comp].re * hr.m * delta[gr.comp * nc + hr.comp].re * x[g] * x[h] / v.re
				}
			}
			hess[r * na + r] -= wg.re
			// Q_Xᵍ at fixed X, whose ε parts are Q_Xθ along each direction.
			qx := wg.scale(1.0 / x[g] - 1.0) - wg * s * vi
			d1[r] = -qx.e1 * x[g]
			d2[r] = -qx.e2 * x[g]
		}
		lu := numeric.lu_factor(hess, na) or {
			return refuse('association', "Q's Hessian in X is singular: ${err.msg()}")
		}
		x1 := lu.solve(d1)!
		x2 := lu.solve(d2)!
		for r, g in act {
			xh[g] = Hd{x[g], x[g] * x1[r], x[g] * x2[r], 0.0}
		}
	}
	mut q := hd(0.0)
	mut pair := hd(0.0)
	for g, gr in a.groups {
		wg := n[gr.comp].scale(gr.m)
		q = q + wg * (xh[g].log() - xh[g]).add(1.0)
		for h, hr in a.groups {
			if a.bonds[g * ng + h] {
				pair = pair + wg * n[hr.comp].scale(hr.m) * xh[g] * xh[h] * delta[gr.comp * nc + hr.comp]
			}
		}
	}
	return q - pair.scale(0.5) / v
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
