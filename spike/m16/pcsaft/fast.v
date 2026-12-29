module eos

import math
import thermo

// PcSaftFast: M16's probe. PC-SAFT without association, what depends on T
// and n alone computed once, F in V alone on plain numbers, and the gradient
// by hand. Constant kij only.
pub struct PcSaftFast {
	PcSaft
}

pub fn fast(m PcSaft) PcSaftFast {
	return PcSaftFast{m}
}

struct FastVolume {
	m    &PcSaftFast
	t    f64
	n    []f64
	nt   f64
	mbar f64
	s0   f64
	s1   f64
	s2   f64
	s3   f64
	w1   f64
	w2   f64
	d    []f64
	a    [7]f64
	b    [7]f64
}

const fast_zc = math.pi / 6.0 * avogadro * 1e-30
const fast_rc = avogadro * 1e-30

pub fn (m &PcSaftFast) volume_function(t f64, n []f64) thermo.VolumeFunction {
	nc := n.len
	mut d := []f64{len: nc}
	mut nt, mut s0, mut s1, mut s2, mut s3 := 0.0, 0.0, 0.0, 0.0, 0.0
	for i, c in m.comps {
		di := c.sigma * (1.0 - 0.12 * math.exp(-3.0 * c.eps / t))
		d[i] = di
		nm := n[i] * c.m
		nt += n[i]
		s0 += nm
		s1 += nm * di
		s2 += nm * di * di
		s3 += nm * di * di * di
	}
	mut w1, mut w2 := 0.0, 0.0
	for i, ci in m.comps {
		for j, cj in m.comps {
			e := (1.0 - m.kij[i * nc + j].c) * math.sqrt(ci.eps * cj.eps) / t
			s := 0.5 * (ci.sigma + cj.sigma)
			w := n[i] * n[j] * ci.m * cj.m * e * s * s * s
			w1 += w
			w2 += w * e
		}
	}
	mbar := s0 / nt
	m1 := (mbar - 1.0) / mbar
	m2 := m1 * (mbar - 2.0) / mbar
	mut a := [7]f64{}
	mut b := [7]f64{}
	for k in 0 .. 7 {
		a[k] = pcsaft_a[k][0] + m1 * pcsaft_a[k][1] + m2 * pcsaft_a[k][2]
		b[k] = pcsaft_b[k][0] + m1 * pcsaft_b[k][1] + m2 * pcsaft_b[k][2]
	}
	return &FastVolume{m, t, n, nt, mbar, s0, s1, s2, s3, w1, w2, d, a, b}
}

// J is a value with its first two derivatives in 1/V.
struct J {
	v  f64
	d  f64
	dd f64
}

@[inline]
fn (a J) + (b J) J {
	return J{a.v + b.v, a.d + b.d, a.dd + b.dd}
}

@[inline]
fn (a J) * (b J) J {
	return J{a.v * b.v, a.d * b.v + a.v * b.d, a.dd * b.v + 2.0 * a.d * b.d + a.v * b.dd}
}

@[inline]
fn (a J) sc(c f64) J {
	return J{c * a.v, c * a.d, c * a.dd}
}

@[inline]
fn (a J) chain(f f64, f1 f64, f2 f64) J {
	return J{f, f1 * a.d, f1 * a.dd + f2 * a.d * a.d}
}

@[inline]
fn (a J) inv() J {
	r := 1.0 / a.v
	return a.chain(r, -r * r, 2.0 * r * r * r)
}

@[inline]
fn (a J) ln() J {
	r := 1.0 / a.v
	return a.chain(math.log(a.v), r, -r * r)
}

fn (c &FastVolume) at(v f64) thermo.VolumeDerivs {
	u := 1.0 / v // F's V enters as u alone but for the hard sphere's V/c
	z1, z2, z3 := fast_zc * c.s1, fast_zc * c.s2, fast_zc * c.s3
	e := J{z3 * u, z3, 0.0}
	om := J{1.0 - e.v, -z3, 0.0}
	oi := om.inv()
	oi2 := oi * oi
	lo := om.ln()
	// hard sphere: V/c * [...], every term with one u divided out
	x := J{u, 1.0, 0.0}
	k := z2 * z2 * z2 / z3
	hs := (x * oi).sc(3.0 * z1 * z2) + (x * oi2).sc(k) + lo.sc(k / z3 - fast_zc * c.s0)
	mut f := hs.sc(1.0 / fast_zc)
	z2j := J{z2 * u, z2, 0.0}
	oi3 := oi2 * oi
	zz := z2j * z2j
	for i, co in c.m.comps {
		if co.m != 1.0 {
			h := 0.5 * c.d[i]
			g := oi + (z2j * oi2).sc(3.0 * h) + (zz * oi3).sc(2.0 * h * h)
			f = f + g.ln().sc(-c.n[i] * (co.m - 1.0))
		}
	}
	// dispersion: polynomials in eta by Horner with two derivatives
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
	i1 := e.chain(p0, p1, p2)
	i2 := e.chain(q0, q1, q2)
	c1 := c.c1(e, oi)
	f = f + (x * i1).sc(-2.0 * math.pi * fast_rc * c.w1) + (x * c1 * i2).sc(-math.pi * fast_rc * c.mbar * c.w2)
	return thermo.VolumeDerivs{
		f:    f.v
		f_v:  -f.d * u * u
		f_vv: u * u * u * (2.0 * f.d + u * f.dd)
	}
}

@[inline]
fn (c &FastVolume) c1(e J, oi J) J {
	t2 := J{2.0 - e.v, -e.d, 0.0}.inv()
	ev := e.v
	a := e.chain(ev * (8.0 - 2.0 * ev), 8.0 - 4.0 * ev, -4.0)
	b := e.chain(ev * (20.0 + ev * (-27.0 + ev * (12.0 - 2.0 * ev))), 20.0 + ev * (-54.0 + ev * (36.0 - 8.0 * ev)), -54.0 + ev * (72.0 - 24.0 * ev))
	oi2 := oi * oi
	s := (a * oi2 * oi2).sc(c.mbar) + (b * oi2 * t2 * t2).sc(1.0 - c.mbar)
	return J{1.0 + s.v, s.d, s.dd}.inv()
}

fn (c &FastVolume) residual(v f64) thermo.Residual {
	vd := c.at(v)
	nc := c.n.len
	u := 1.0 / v
	z0, z1, z2, z3 := fast_zc * c.s0 * u, fast_zc * c.s1 * u, fast_zc * c.s2 * u, fast_zc * c.s3 * u
	o := 1.0 / (1.0 - z3)
	lo := math.log(1.0 - z3)
	q := v / fast_zc
	z22 := z2 * z2
	mut g0 := -q * lo
	mut g1 := q * 3.0 * z2 * o
	mut g2 := q * (3.0 * z1 * o + 3.0 * z22 / z3 * o * o + 3.0 * z22 / (z3 * z3) * lo)
	mut g3 := q * (3.0 * z1 * z2 * o * o + z22 * z2 * o * o * (2.0 * o / z3 - 1.0 / (z3 * z3)) - 2.0 * z22 * z2 / (z3 * z3 * z3) * lo - (z22 * z2 / (z3 * z3) - z0) * o)
	mut f_n := []f64{len: nc}
	mut f_t := 0.0
	// dispersion's parts
	mut i1, mut d1, mut i2, mut d2 := 0.0, 0.0, 0.0, 0.0
	mut i1m, mut i2m := 0.0, 0.0
	mb := c.mbar
	dm1 := 1.0 / (mb * mb)
	dm2 := (3.0 * mb - 4.0) / (mb * mb * mb)
	for j := 6; j >= 0; j-- {
		d1 = d1 * z3 + i1
		i1 = i1 * z3 + c.a[j]
		d2 = d2 * z3 + i2
		i2 = i2 * z3 + c.b[j]
		i1m = i1m * z3 + dm1 * pcsaft_a[j][1] + dm2 * pcsaft_a[j][2]
		i2m = i2m * z3 + dm1 * pcsaft_b[j][1] + dm2 * pcsaft_b[j][2]
	}
	c1 := c.c1(J{z3, 1.0, 0.0}, J{o, o * o, 2.0 * o * o * o})
	t2 := 1.0 / (2.0 - z3)
	pa := z3 * (8.0 - 2.0 * z3) * o * o * o * o
	pb := z3 * (20.0 + z3 * (-27.0 + z3 * (12.0 - 2.0 * z3))) * o * o * t2 * t2
	c1m := -c1.v * c1.v * (pa - pb)
	k1 := -2.0 * math.pi * fast_rc * u
	k2 := -math.pi * fast_rc * u
	g3 += k1 * c.w1 * d1 + k2 * mb * c.w2 * (c1.d * i2 + c1.v * d2)
	gm := k1 * c.w1 * i1m + k2 * c.w2 * (c1.v * i2 + mb * (c1m * i2 + c1.v * i2m))
	f_t += -k1 * c.w1 * i1 / c.t - 2.0 * k2 * mb * c.w2 * c1.v * i2 / c.t
	mut ch2, mut ch3 := 0.0, 0.0
	for i, co in c.m.comps {
		if co.m != 1.0 {
			h := 0.5 * c.d[i]
			x := h * z2 * o
			g := o * (1.0 + 3.0 * x + 2.0 * x * x)
			w := -c.n[i] * (co.m - 1.0) / g
			ch2 += w * o * o * h * (3.0 + 4.0 * x)
			ch3 += w * o * o * (1.0 + 6.0 * x + 6.0 * x * x)
			f_n[i] -= (co.m - 1.0) * math.log(g)
			dd := (c.d[i] - co.sigma) * 3.0 * co.eps / (c.t * c.t)
			f_t += w * 0.5 * dd * z2 * o * o * (3.0 + 4.0 * x)
		}
	}
	g2 += ch2
	g3 += ch3
	for i, co in c.m.comps {
		di := c.d[i]
		dd := (di - co.sigma) * 3.0 * co.eps / (c.t * c.t)
		mz := co.m * fast_zc * u
		f_n[i] += mz * (g0 + di * (g1 + di * (g2 + di * g3))) + gm * (co.m - mb) / c.nt
		f_t += c.n[i] * mz * dd * (g1 + di * (2.0 * g2 + 3.0 * di * g3))
		mut y1, mut y2 := 0.0, 0.0
		for j, cj in c.m.comps {
			e := (1.0 - c.m.kij[i * nc + j].c) * math.sqrt(co.eps * cj.eps) / c.t
			s := 0.5 * (co.sigma + cj.sigma)
			w := c.n[j] * co.m * cj.m * e * s * s * s
			y1 += w
			y2 += w * e
		}
		f_n[i] += 2.0 * (k1 * i1 * y1 + k2 * mb * c1.v * i2 * y2)
	}
	return thermo.Residual{
		f:    vd.f
		f_v:  vd.f_v
		f_vv: vd.f_vv
		f_t:  f_t
		f_n:  f_n
	}
}

pub fn (m &PcSaftFast) residual(t f64, v f64, n []f64) thermo.Residual {
	return m.volume_function(t, n).residual(v)
}

pub fn (m &PcSaftFast) components() []thermo.Component {
	return m.PcSaft.components()
}

pub fn (m &PcSaftFast) min_volume(n []f64) f64 {
	return m.PcSaft.min_volume(n)
}

pub fn (m &PcSaftFast) residual2(t f64, v f64, n []f64) thermo.Residual2 {
	return m.PcSaft.residual2(t, v, n)
}

pub fn (m &PcSaftFast) branches(t f64, n []f64) thermo.BranchLimits {
	return m.PcSaft.branches(t, n)
}
