// M7 step 0 spike: Naphtali–Sandholm through the phase seam (D5, D7, D8,
// D12), on a PR depropanizer, ChemSep's case in spike/chemsep/write_case.py,
// and an NRTL methanol–water column. For each column it prints the exact
// Jacobian's worst gap from central differences at the start and at the
// answer, Newton's iterations from the D8 start with each residual, how often
// a stage's iterate lacked the root asked for, the time, and the answer
// checked from scratch: each stage's balances and ln fᵢ, and each liquid's
// stability. Given ChemSep's answer, it compares the profiles.
//
//     v -prod run spike/column [component dir [chemsep.json]]
//
// The component directory replaces the database's compounds of the same CAS
// (components.open's extra), so the depropanizer can run on ChemSep's own
// numbers (spike/chemsep/pcd.py). It's run from the repository root. Not
// part of the simulator.
module main

import components
import flash
import math
import numeric
import os
import thermo
import time
import x.json2

// Column is a column with a total condenser (stage 0) and a partial
// reboiler (the last stage), one feed whole on its stage, and two specs: the
// reflux ratio, as the distillate's share of the liquid leaving the
// condenser, and the bottoms' flow, in place of the reboiler's energy
// balance. Variables are D5's, each stage's block [v, l, T].
struct Column {
	name       string
	fluid      thermo.Fluid
	nc         int
	ns         int
	p          f64   // Pa, every stage
	feed_stage int   // 0-based
	feed       []f64 // mol/s
	ftot       f64
	feed_h     f64 // J/s
	feed_t     f64 // K
	feed_q     f64 // the feed's liquid fraction
	s1         f64 // D/L₀ = 1/R
	bottoms    f64 // mol/s
	// cmo puts constant molar overflow in place of the energy balances, as
	// ChemSep's "Enthalpy None" does: Lⱼ = Lⱼ₋₁, plus the feed's liquid.
	cmo bool
	// fd_h takes each phase's residual H as ChemSep's log suggests it does:
	// −RT²Σnᵢ[ln φᵢ(T + h) − ln φᵢ(T)]/h, h = float32(1e-3) K.
	fd_h bool
mut:
	calls          int
	missing_liquid int // a liquid composition whose only root is vapour-like
	missing_vapour int // a vapour composition whose only root is liquid-like
}

// Side is one phase of a stage: its state, ln φ's derivatives, its H and
// Cp, and each component's partial molar H, hᵢⁱᵍ(T) − RT²(∂ln φᵢ/∂T).
struct Side {
	st   thermo.State
	d    thermo.LnPhiDerivs
	h    f64 // J/s
	cp   f64 // J/(s·K)
	hbar []f64
}

fn (c &Column) h_ig(k int, t f64) f64 {
	ig := c.fluid.ideal[k]
	dhf := ig.dhf or { 0.0 }
	return dhf + ig.cp.int_cp(thermo.t_ref, t)
}

fn (mut c Column) side(t f64, n []f64, root thermo.Root) !Side {
	m := c.fluid.model
	st := m.phase(t, c.p, n, root)!
	c.calls++
	other_root := if root == .liquid { thermo.Root.vapor } else { thermo.Root.liquid }
	other := m.phase(t, c.p, n, other_root)!
	if other.v == st.v {
		label := m.phase_label(st)
		if root == .liquid && label == .vapor {
			c.missing_liquid++
		}
		if root == .vapor && label != .vapor {
			c.missing_vapour++
		}
	}
	d := m.ln_phi_derivs(st)!
	pr := c.fluid.props(st)
	mut hbar := []f64{len: c.nc}
	for k in 0 .. c.nc {
		hbar[k] = c.h_ig(k, t) - thermo.r_gas * t * t * d.dt[k]
	}
	mut h := pr.h
	if r_scale != 1.0 {
		// Another gas constant in the residual H (SPIKE_R, J/(mol·K)).
		mut hig := 0.0
		for k in 0 .. c.nc {
			hig += n[k] * c.h_ig(k, t)
			hbar[k] = c.h_ig(k, t) + (hbar[k] - c.h_ig(k, t)) * r_scale
		}
		h = hig + (pr.h - hig) * r_scale
	}
	if c.fd_h {
		step := f64(f32(1e-3))
		up := m.phase(t + step, c.p, n, root)!
		h = 0.0
		for k in 0 .. c.nc {
			h += n[k] * (c.h_ig(k, t) - thermo.r_gas * t * t * (up.ln_phi[k] - st.ln_phi[k]) / step)
		}
	}
	return Side{
		st:   st
		d:    d
		h:    h
		cp:   pr.cp
		hbar: hbar
	}
}

fn sum(a []f64) f64 {
	mut s := 0.0
	for v in a {
		s += v
	}
	return s
}

fn (c &Column) block() int {
	return 2 * c.nc + 1
}

// eval is D5's residual and, if asked, its exact Jacobian (row-major).
fn (mut c Column) eval(x []f64, want_jac bool) !([]f64, []f64) {
	nc := c.nc
	m := c.block()
	n := c.ns * m
	mut liq := []Side{cap: c.ns}
	mut vap := []Side{cap: c.ns}
	for j in 0 .. c.ns {
		o := j * m
		t := x[o + 2 * nc]
		for k in 0 .. 2 * nc {
			if !(x[o + k] > 0.0) {
				return error('stage ${j + 1}: a flow is ${x[o + k]}')
			}
		}
		liq << c.side(t, x[o + nc..o + 2 * nc].clone(), .liquid)!
		vap << c.side(t, x[o..o + nc].clone(), .vapor)!
	}
	fref := c.ftot
	href := c.ftot * 1e4
	mut f := []f64{len: n}
	mut jac := if want_jac { []f64{len: n * n} } else { []f64{} }
	for j in 0 .. c.ns {
		o := j * m
		vt := sum(x[o..o + nc])
		lt := sum(x[o + nc..o + 2 * nc])
		lout := if j == 0 { 1.0 + c.s1 } else { 1.0 }
		for i in 0 .. nc {
			mut mi := lout * x[o + nc + i]
			if j > 0 {
				mi += x[o + i] - x[o - m + nc + i]
			}
			if j < c.ns - 1 {
				mi -= x[o + m + i]
			}
			if j == c.feed_stage {
				mi -= c.feed[i]
			}
			f[o + i] = mi / fref
			f[o + nc + i] = math.log(x[o + i] / vt) + vap[j].st.ln_phi[i] - math.log(x[o + nc + i] / lt) - liq[j].st.ln_phi[i]
			if want_jac {
				r := o + i
				jac[r * n + o + nc + i] = lout / fref
				if j > 0 {
					jac[r * n + o + i] = 1.0 / fref
					jac[r * n + o - m + nc + i] = -1.0 / fref
				}
				if j < c.ns - 1 {
					jac[r * n + o + m + i] = -1.0 / fref
				}
				e := o + nc + i
				for k in 0 .. nc {
					dik := if i == k { 1.0 } else { 0.0 }
					jac[e * n + o + k] = dik / x[o + i] - 1.0 / vt + vap[j].d.dn[i * nc + k] / vt
					jac[e * n + o + nc + k] = -(dik / x[o + nc + i] - 1.0 / lt) - liq[j].d.dn[i * nc + k] / lt
				}
				jac[e * n + o + 2 * nc] = vap[j].d.dt[i] - liq[j].d.dt[i]
			}
		}
		r := o + 2 * nc
		if j == 0 {
			// The condenser's vapour is incipient: its scale is set to L₀.
			f[r] = (vt - lt) / fref
			if want_jac {
				for k in 0 .. nc {
					jac[r * n + o + k] = 1.0 / fref
					jac[r * n + o + nc + k] = -1.0 / fref
				}
			}
		} else if j == c.ns - 1 {
			f[r] = (lt - c.bottoms) / fref
			if want_jac {
				for k in 0 .. nc {
					jac[r * n + o + nc + k] = 1.0 / fref
				}
			}
		} else if c.cmo {
			lp := sum(x[o - m + nc..o - m + 2 * nc])
			qf := if j == c.feed_stage { c.feed_q * c.ftot } else { 0.0 }
			f[r] = (lt - lp - qf) / fref
			if want_jac {
				for k in 0 .. nc {
					jac[r * n + o + nc + k] = 1.0 / fref
					jac[r * n + o - m + nc + k] = -1.0 / fref
				}
			}
		} else {
			mut h := liq[j].h + vap[j].h - liq[j - 1].h - vap[j + 1].h
			if j == c.feed_stage {
				h -= c.feed_h
			}
			f[r] = h / href
			if want_jac {
				for k in 0 .. nc {
					jac[r * n + o + nc + k] = liq[j].hbar[k] / href
					jac[r * n + o + k] = vap[j].hbar[k] / href
					jac[r * n + o - m + nc + k] = -liq[j - 1].hbar[k] / href
					jac[r * n + o + m + k] = -vap[j + 1].hbar[k] / href
				}
				jac[r * n + o + 2 * nc] = (liq[j].cp + vap[j].cp) / href
				jac[r * n + o - m + 2 * nc] = -liq[j - 1].cp / href
				jac[r * n + o + m + 2 * nc] = -vap[j + 1].cp / href
			}
		}
	}
	return f, jac
}

// jacobian_gap is the exact Jacobian's worst gap from central differences:
// each entry's |J − J_fd| over (|J| + its row's largest |J|·1e-8), the
// smaller of two steps' (1e-4 and 1e-6 of the variable; 1e-4 and 1e-6 K).
// One step alone isn't enough: E's diagonal, 1/lᵢ − 1/L − ∂ln φᵢ/∂lᵢ, is a
// small difference of large terms, so its gap at a large step is the
// differences' truncation (2e-3 at the start), and a trace flow's small step
// is lost in E's rounding (1.3e-3 at the answer).
fn (mut c Column) jacobian_gap(x []f64) !f64 {
	_, jac := c.eval(x, true)!
	n := x.len
	mut rowmax := []f64{len: n}
	for r in 0 .. n {
		for q in 0 .. n {
			rowmax[r] = math.max(rowmax[r], math.abs(jac[r * n + q]))
		}
	}
	mut worst := 0.0
	mut at := ''
	for q in 0 .. n {
		is_t := q % c.block() == 2 * c.nc
		mut best := []f64{len: n, init: math.inf(1)}
		mut fds := []f64{len: n}
		for rel in [1e-4, 1e-6] {
			h := if is_t { rel } else { rel * math.abs(x[q]) }
			mut xp := x.clone()
			mut xm := x.clone()
			xp[q] += h
			xm[q] -= h
			fp, _ := c.eval(xp, false)!
			fm, _ := c.eval(xm, false)!
			for r in 0 .. n {
				fd := (fp[r] - fm[r]) / (2.0 * h)
				gap := math.abs(jac[r * n + q] - fd) / (math.abs(jac[r * n + q]) + 1e-8 * rowmax[r])
				if gap < best[r] {
					best[r] = gap
					fds[r] = fd
				}
			}
		}
		for r in 0 .. n {
			if best[r] > worst {
				worst = best[r]
				at = 'row ${c.what(r)}, column ${c.what(q)}: exact ${jac[r * n + q]:.6e}, differences ${fds[r]:.6e}'
			}
		}
	}
	if debug {
		println('   worst at ${at}')
	}
	return worst
}

const debug = os.getenv('SPIKE_DEBUG') != ''

const r_scale = if os.getenv('SPIKE_R') != '' {
	os.getenv('SPIKE_R').f64() / thermo.r_gas
} else {
	1.0
}

// what names a row or column: its stage (1-based) and kind.
fn (c &Column) what(r int) string {
	m := c.block()
	j := r / m
	k := r % m
	kind := if k < c.nc {
		'M/v ${k}'
	} else if k < 2 * c.nc {
		'E/l ${k - c.nc}'
	} else {
		'H/T'
	}
	return 'stage ${j + 1} ${kind}'
}

fn norm_inf(f []f64) f64 {
	mut s := 0.0
	for v in f {
		s = math.max(s, math.abs(v))
	}
	return s
}

fn norm2(f []f64) f64 {
	mut s := 0.0
	for v in f {
		s += v * v
	}
	return math.sqrt(s)
}

struct Newton {
	x          []f64
	norms      []f64
	alphas     []f64
	iterations int
}

// newton is D7's Newton: each step held to 10 K in T and to 90% of each
// falling flow, then a backtracking line search on |F|₂.
fn (mut c Column) newton(x0 []f64) !Newton {
	mut x := x0.clone()
	mut norms := []f64{}
	mut alphas := []f64{}
	n := x.len
	m := c.block()
	for it in 0 .. 60 {
		f, jac := c.eval(x, true)!
		norms << norm_inf(f)
		if debug {
			mut worst := 0
			for r in 0 .. f.len {
				if math.abs(f[r]) > math.abs(f[worst]) {
					worst = r
				}
			}
			println('   it ${it}: |F| ${norm_inf(f):.3e} at ${c.what(worst)}')
		}
		if norm_inf(f) < (if c.fd_h { 1e-9 } else { 1e-12 }) {
			return Newton{x, norms, alphas, it}
		}
		// Columns scaled by their flows: a trace component's 1/l entries
		// otherwise make the LU's pivot test call the matrix singular.
		mut scaled := jac.clone()
		for r in 0 .. n {
			for q in 0 .. n {
				if q % m != 2 * c.nc {
					scaled[r * n + q] *= x[q]
				}
			}
		}
		lu := numeric.lu_factor(scaled, n)!
		mut dx := lu.solve(f.map(-it))!
		for q in 0 .. n {
			if q % m != 2 * c.nc {
				dx[q] *= x[q]
			}
		}
		// The step as a whole is held to 10 K in T; each flow on its own is
		// held above a tenth of its value (a trace flow can't throttle the
		// rest, as scaling the whole step by it did: 60 iterations, no
		// convergence).
		mut alpha := 1.0
		for q in 0 .. n {
			if q % m == 2 * c.nc && math.abs(dx[q]) > 10.0 {
				alpha = math.min(alpha, 10.0 / math.abs(dx[q]))
			}
		}
		f0 := norm2(f)
		mut next := x.clone()
		for _ in 0 .. 30 {
			for q in 0 .. n {
				next[q] = x[q] + alpha * dx[q]
				if q % m != 2 * c.nc {
					next[q] = math.max(next[q], 0.1 * x[q])
				}
			}
			fn_, _ := c.eval(next, false) or {
				alpha /= 2.0
				continue
			}
			if norm2(fn_) <= (1.0 - 1e-4 * alpha) * f0 {
				break
			}
			alpha /= 2.0
		}
		alphas << alpha
		x = next.clone()
	}
	return error('no convergence in 60 iterations; |F| ${norms#[-3..]}')
}

fn wilson(c thermo.Component, t f64, p f64) f64 {
	return c.pc / p * math.exp(5.373 * (1.0 + c.omega) * (1.0 - c.tc / t))
}

// start is D8's: a split by Wilson's K fills the distillate (sharp, but for
// 1e-4 of each component, so no flow is 0), the flows are constant molar
// overflow from the reflux, and then, by `products`:
// - false, D8 as written: T linear between the products' bubble points, and
//   each stage's compositions a PT flash of the feed at its T (Wilson's K
//   where it's one phase);
// - true: each stage's liquid linear between the products' compositions,
//   at its bubble point, its vapour the bubble point's.
fn (mut c Column) start(products bool) ![]f64 {
	nc := c.nc
	m := c.block()
	comps := c.fluid.model.components()
	z := c.feed.map(it / c.ftot)
	d := c.ftot - c.bottoms
	tf := c.feed_t
	kf := []f64{len: nc, init: wilson(comps[index], tf, c.p)}
	// The components by falling K, by selection: no closure.
	mut order := []int{len: nc, init: index}
	for a in 0 .. nc {
		for b in a + 1 .. nc {
			if kf[order[b]] > kf[order[a]] {
				order[a], order[b] = order[b], order[a]
			}
		}
	}
	mut dist := []f64{len: nc}
	mut left := d * (1.0 - 1e-4)
	for i in order {
		take := math.min(left, c.feed[i] * (1.0 - 1e-4))
		dist[i] = take + 1e-4 * d * c.feed[i] / c.ftot
		left -= take
	}
	bott := []f64{len: nc, init: c.feed[index] - dist[index]}
	t_top := flash.pvf(c.fluid.model, c.p, 0.0, dist)!.t
	t_bot := flash.pvf(c.fluid.model, c.p, 0.0, bott)!.t
	q := c.feed_q
	reflux := d / c.s1
	mut x := []f64{len: c.ns * m}
	for j in 0 .. c.ns {
		t := t_top + (t_bot - t_top) * f64(j) / f64(c.ns - 1)
		lj := if j == c.ns - 1 {
			c.bottoms
		} else if j < c.feed_stage {
			reflux
		} else {
			reflux + q * c.ftot
		}
		vj := if j == 0 {
			reflux
		} else if j <= c.feed_stage {
			reflux + d
		} else {
			reflux + d - (1.0 - q) * c.ftot
		}
		mut xs := z.clone()
		mut ys := z.clone()
		mut tj := t
		if products {
			w := f64(j) / f64(c.ns - 1)
			for i in 0 .. nc {
				xs[i] = (1.0 - w) * dist[i] / d + w * bott[i] / c.bottoms
			}
			b := flash.pvf(c.fluid.model, c.p, 0.0, xs)!
			tj = b.t
			for i in 0 .. nc {
				ys[i] = b.phases[0].state.n[i]
			}
		}
		r := if products {
			flash.FlashResult{}
		} else {
			flash.pt(c.fluid.model, t, c.p, z) or { flash.FlashResult{} }
		}
		if products {
		} else if r.phases.len == 2 {
			for i in 0 .. nc {
				ys[i] = r.phases[0].state.n[i]
				xs[i] = r.phases[1].state.n[i]
			}
		} else {
			k := []f64{len: nc, init: wilson(comps[index], t, c.p)}
			sy := sum([]f64{len: nc, init: k[index] * z[index]})
			sx := sum([]f64{len: nc, init: z[index] / k[index]})
			liquid := sy > 1.0 // below the bubble point by Wilson: the feed is liquid
			for i in 0 .. nc {
				if liquid {
					ys[i] = k[i] * z[i] / sy
				} else {
					xs[i] = z[i] / k[i] / sx
				}
			}
		}
		o := j * m
		for i in 0 .. nc {
			x[o + i] = vj * ys[i] / sum(ys)
			x[o + nc + i] = lj * xs[i] / sum(xs)
		}
		x[o + 2 * nc] = tj
	}
	return x
}

// check is the answer checked from scratch, outside eval: each stage's
// component balances over the flows through it, the whole column's, the
// largest |ln fᵢⱽ − ln fᵢᴸ| from the model called afresh, and each stage's
// liquid by the tangent-plane test.
fn (mut c Column) check(x []f64) !string {
	nc := c.nc
	m := c.block()
	mut worst_stage := 0.0
	mut worst_lnf := 0.0
	mut unstable := []int{}
	for j in 0 .. c.ns {
		o := j * m
		t := x[o + 2 * nc]
		mut through := 0.0
		for i in 0 .. nc {
			mut inn := c.feed[i] * (if j == c.feed_stage { 1.0 } else { 0.0 })
			if j > 0 {
				inn += x[o - m + nc + i]
			}
			if j < c.ns - 1 {
				inn += x[o + m + i]
			}
			mut out := x[o + nc + i] * (if j == 0 { 1.0 + c.s1 } else { 1.0 })
			if j > 0 {
				out += x[o + i]
			}
			through = math.max(through, inn)
			worst_stage = math.max(worst_stage, math.abs(inn - out) / math.max(inn, out))
		}
		l := x[o + nc..o + 2 * nc].clone()
		v := x[o..o + nc].clone()
		ls := c.fluid.model.phase(t, c.p, l, .liquid)!
		vs := c.fluid.model.phase(t, c.p, v, .vapor)!
		for i in 0 .. nc {
			lf := math.log(v[i] / sum(v)) + vs.ln_phi[i] - math.log(l[i] / sum(l)) - ls.ln_phi[i]
			worst_lnf = math.max(worst_lnf, math.abs(lf))
		}
		st := flash.stability(c.fluid.model, t, c.p, l.map(it / sum(l)))!
		if !st.stable {
			unstable << j + 1
		}
	}
	mut worst_col := 0.0
	for i in 0 .. nc {
		d := c.s1 * x[nc + i]
		b := x[(c.ns - 1) * m + nc + i]
		worst_col = math.max(worst_col, math.abs(c.feed[i] - d - b) / c.feed[i])
	}
	return 'stage balances ${worst_stage:.2e}, column ${worst_col:.2e}, |Δln f| ${worst_lnf:.2e}, unstable liquids ${unstable}'
}

fn (mut c Column) duties(x []f64) !(f64, f64) {
	nc := c.nc
	m := c.block()
	n := c.ns - 1
	t0 := x[2 * nc]
	l0 := c.side(t0, x[nc..2 * nc].clone(), .liquid)!
	v1 := c.side(x[m + 2 * nc], x[m..m + nc].clone(), .vapor)!
	qc := (1.0 + c.s1) * l0.h - v1.h
	ln := c.side(x[n * m + 2 * nc], x[n * m + nc..n * m + 2 * nc].clone(), .liquid)!
	vn := c.side(x[n * m + 2 * nc], x[n * m..n * m + nc].clone(), .vapor)!
	lp := c.side(x[(n - 1) * m + 2 * nc], x[(n - 1) * m + nc..(n - 1) * m + 2 * nc].clone(),
		.liquid)!
	qr := ln.h + vn.h - lp.h
	return qc, qr
}

fn new_column(name string, fluid thermo.Fluid, ns int, feed_stage int, p f64, feed []f64, tf f64, reflux f64, bottoms f64) !Column {
	ftot := sum(feed)
	r := flash.pt(fluid.model, tf, p, feed.map(it / ftot))!
	mut h := 0.0
	mut q := 0.0
	for ph in r.phases {
		h += ph.fraction * ftot * fluid.props(ph.state).h
		if ph.label != .vapor {
			q += ph.fraction
		}
	}
	return Column{
		name:       name
		fluid:      fluid
		nc:         feed.len
		ns:         ns
		p:          p
		feed_stage: feed_stage
		feed:       feed
		ftot:       ftot
		feed_h:     h
		feed_t:     tf
		feed_q:     q
		s1:         1.0 / reflux
		bottoms:    bottoms
	}
}

fn run(mut c Column, chemsep string) ! {
	println('== ${c.name}: ${c.ns} stages, feed on ${c.feed_stage + 1}, q = ${c.feed_q:.4f}')
	x8 := c.start(false)!
	println('   Jacobian at the D8 start: worst gap from central differences ${c.jacobian_gap(x8)!:.2e}')
	c.calls, c.missing_liquid, c.missing_vapour = 0, 0, 0
	if s := c.newton(x8) {
		println('   Newton from the D8 start as written: ${s.iterations} iterations, |F|∞ ${s.norms.map('${it:.1e}')}')
	} else {
		println('   Newton from the D8 start as written: ${err}')
	}
	println('   ... iterates without the root asked for: ${c.missing_liquid} liquid, ${c.missing_vapour} vapour, of ${c.calls}')
	x0 := c.start(true)!
	c.calls, c.missing_liquid, c.missing_vapour = 0, 0, 0
	t0 := time.sys_mono_now()
	sol := c.newton(x0)!
	ms := f64(time.sys_mono_now() - t0) / 1e6
	calls, ml, mv := c.calls, c.missing_liquid, c.missing_vapour
	println('   Newton from the products start: ${sol.iterations} iterations, ${ms:.1f} ms, ${calls} phase calls')
	println('   |F|∞ by iteration: ${sol.norms.map('${it:.1e}')}')
	println('   step lengths: ${sol.alphas.map('${it:.3g}')}')
	println('   iterates without the root asked for: ${ml} liquid compositions with only a vapour-like root, ${mv} vapour compositions with only a liquid-like root, of ${calls}')
	println('   Jacobian at the answer: worst gap ${c.jacobian_gap(sol.x)!:.2e}')
	println('   check: ${c.check(sol.x)!}')
	qc, qr := c.duties(sol.x)!
	m := c.block()
	println('   duties: condenser ${qc / 1e3:.6f} kW, reboiler ${qr / 1e3:.6f} kW; distillate ${c.s1 * sum(sol.x[c.nc..2 * c.nc]):.10f} mol/s')
	for j in 0 .. c.ns {
		o := j * m
		lt := sum(sol.x[o + c.nc..o + 2 * c.nc])
		println('   stage ${j + 1:2}  T ${sol.x[o + 2 * c.nc]:.10f}  V ${sum(sol.x[o..o + c.nc]):.8f}  L ${lt:.8f}  x ${sol.x[o + c.nc..o + 2 * c.nc].map('${it / lt:.8f}')}')
	}
	if chemsep != '' {
		raw := json2.decode[json2.Any](os.read_file(chemsep)!)!
		ts := raw.as_map()['T'] or { return error('no T') }.as_array()
		xs := raw.as_map()['x'] or { return error('no x') }.as_array()
		mut dt := 0.0
		mut dx := 0.0
		for j in 0 .. c.ns {
			o := j * m
			dt = math.max(dt, math.abs(sol.x[o + 2 * c.nc] - ts[j].f64()))
			lt := sum(sol.x[o + c.nc..o + 2 * c.nc])
			for i in 0 .. c.nc {
				xi := xs[i].as_array()[j].f64()
				dx = math.max(dx, math.abs(sol.x[o + c.nc + i] / lt - xi))
			}
		}
		println('   against ChemSep: worst |ΔT| ${dt:.3e} K, worst |Δx| ${dx:.3e}')
	}
}

fn main() {
	extra := if os.args.len > 1 { [os.args[1]] } else { []string{} }
	chemsep := if os.args.len > 2 { os.args[2] } else { '' }
	cmo := os.args.len > 3 && os.args[3] == 'cmo'
	fd_h := os.args.len > 3 && os.args[3] == 'fd'
	db := components.open(components.data_root(), extra)!
	pr := db.fluid(.pr, ['74-84-0', '74-98-6', '106-97-8', '109-66-0'])!
	mut dep := new_column('PR depropanizer', pr, 20, 9, 1.5e6, [10.0, 30.0, 50.0, 10.0],
		320.0, 2.5, 60.0)!
	if fd_h {
		dep = Column{
			...dep
			name: 'PR depropanizer, H by ChemSep-like differences'
			fd_h: true
		}
		run(mut dep, chemsep)!
		return
	}
	if cmo {
		dep = Column{
			...dep
			name: 'PR depropanizer, constant molar overflow'
			cmo:  true
		}
		run(mut dep, chemsep)!
		return
	}
	run(mut dep, chemsep)!
	nrtl := db.gamma_phi(['methanol', 'water'], liquid: .nrtl)!.fluid
	mut mw := new_column('NRTL methanol–water', nrtl, 15, 7, 101325.0, [50.0, 50.0], 330.0,
		1.5, 50.0)!
	run(mut mw, '')!
}
