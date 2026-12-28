// M13 step 0: a vessel's state, T and P and its phases from what it holds (n,
// U) and its volume, by Newton on the phases' own amounts, T and ln P
// together (spike/m13/phasediff's system with U and V as the
// specifications), started from the state an instant before. Beside it, the
// plan's probe: Newton on T and ln P alone, each residual a PT flash.
//
//     v -prod -cc gcc run spike/m13/vessel states [CASE]
//     v -prod -cc gcc run spike/m13/vessel drum 2|4 MINUTES TOLERANCE
//
// states moves each hard case a small step, a larger and a large one; drum
// runs Gonçalves, Castier and Araújo's examples 2 and 4 (2007) with exact
// derivatives. It's run from the repository root. Not part of the simulator.
module main

import components
import flash
import math
import numeric
import os
import spike.m13.phasediff { Eval, Spec }
import thermo
import time

// Held is a vessel's state: its phases at (T, P).
struct Held {
	t       f64
	p       f64
	phases  []Eval
	steps   int
	flashes int
}

struct Vessel {
	fl thermo.Fluid
	v  f64
}

const uv = [Spec.u, .v]!

fn root_of(label thermo.PhaseLabel) thermo.Root {
	return if label == .vapor { thermo.Root.vapor } else { thermo.Root.liquid }
}

// newton is the state with these phases, from h's amounts, T and P. An error
// says a phase ran out (its place), or that it didn't settle.
struct Gone {
	Error
	phase int
}

fn (g Gone) msg() string {
	return 'phase ${g.phase} ran out'
}

fn (k Vessel) newton(h Held, n []f64, u f64) !Held {
	fl := k.fl
	nc, np := n.len, h.phases.len
	total := numeric.sum(n)
	// The amounts start as the last instant's shares of what's held now.
	mut own := [][]f64{len: np, init: []f64{len: nc}}
	for i in 0 .. nc {
		mut was := 0.0
		for ph in h.phases {
			was += ph.n[i]
		}
		for q, ph in h.phases {
			own[q][i] = if was > 0.0 { n[i] * ph.n[i] / was } else { n[i] / np }
		}
	}
	mut t, mut lp := h.t, math.log(h.p)
	mut last := math.inf(1)
	for it in 0 .. 60 {
		p := math.exp(lp)
		mut phases := []Eval{cap: np}
		for q in 0 .. np {
			phases << phasediff.evaluate(fl, t, p, own[q], root_of(h.phases[q].label), h.phases[q].label)!
		}
		sy := phasediff.system(phases, t, p, uv, 0.0)!
		m := np * nc
		mut b := []f64{len: m + 2}
		mut worst := 0.0
		for i, g in sy.gaps {
			b[i] = -g * sy.scale[i]
			worst = math.max(worst, math.abs(g))
		}
		du, dv := u - sy.values[0], k.v - sy.values[1]
		b[m], b[m + 1] = du * sy.scale[m], dv * sy.scale[m + 1]
		worst = math.max(worst, math.max(math.abs(du) / (total * 8.314 * t), math.abs(dv) / k.v))
		if worst < 1e-10 || (worst < 1e-8 && worst >= last) {
			return Held{t, p, phases, it, 0}
		}
		last = worst
		x := sy.lu.solve(b)!
		mut step := 1.0
		step = math.min(step, 0.1 * t / math.max(math.abs(x[m]), 1e-300))
		step = math.min(step, 1.0 / math.max(math.abs(x[m + 1]), 1e-300))
		for q in 0 .. np {
			for i in 0 .. nc {
				if x[q * nc + i] < 0.0 {
					step = math.min(step, 0.9 * own[q][i] / -x[q * nc + i])
				}
			}
		}
		for q in 0 .. np {
			for i in 0 .. nc {
				own[q][i] += step * x[q * nc + i]
			}
			if np > 1 && numeric.sum(own[q]) < 1e-12 * total {
				return Gone{
					phase: q
				}
			}
		}
		t += step * x[m]
		lp += step * x[m + 1]
	}
	return error('not settled')
}

// state is the vessel's state from the one before: Newton with its phases,
// fewer if one runs out, and more if a lone phase, or a set, is unstable.
fn (k Vessel) state(h Held, n []f64, u f64, check bool) !Held {
	total := numeric.sum(n)
	mut now := h
	mut flashes, mut steps := 0, 0
	for _ in 0 .. 8 {
		got := k.newton(now, n, u) or {
			if err is Gone {
				mut left := now.phases.clone()
				left.delete(err.phase)
				now = Held{
					...now
					phases: left
				}
				continue
			}
			return err
		}
		steps += got.steps
		if !check && got.phases.len > 1 {
			return Held{
				...got
				steps:   steps
				flashes: flashes
			}
		}
		// Stable as it is? Each phase's trials are Michelsen's.
		r := flash.pt(k.fl.model, got.t, got.p, n.map(it / total))!
		flashes++
		other := phasediff.of_flash(k.fl, r, total)!
		if other.len == 1 && got.phases.len == 1
			&& math.abs(other[0].v / got.phases[0].v - 1.0) > 1e-3 {
			// A lone phase past its limit, a vapour colder than its dew point:
			// the other phase takes some of it, and Newton shares it out.
			now = Held{
				t:      got.t
				p:      got.p
				phases: [
					phasediff.evaluate(k.fl, got.t, got.p, n.map(it / 2.0), .vapor, .vapor)!,
					phasediff.evaluate(k.fl, got.t, got.p, n.map(it / 2.0), .liquid, .liquid)!,
				]
			}
			continue
		}
		if r.phases.len <= got.phases.len {
			return Held{
				...got
				steps:   steps
				flashes: flashes
			}
		}
		now = Held{
			t:      got.t
			p:      got.p
			phases: other
		}
	}
	return error('its phases come and go')
}

struct Case {
	name string
	fl   thermo.Fluid
	z    []f64
	t    f64
	p    f64
	beta f64 = -1.0 // of a pure compound boiling
}

fn at(c Case, t f64, p f64) !(f64, f64, []Eval, f64) {
	mut phases := []Eval{}
	mut pp := p
	if c.beta >= 0.0 {
		r := flash.tvf(c.fl.model, t, c.beta, c.z)!
		phases, pp = phasediff.of_flash(c.fl, r, 1.0)!, r.p
	} else {
		phases = phasediff.of_flash(c.fl, flash.pt(c.fl.model, t, p, c.z)!, 1.0)!
	}
	mut u, mut v := 0.0, 0.0
	for ph in phases {
		u += ph.h - pp * ph.v
		v += ph.v
	}
	return u, v, phases, pp
}

fn (k Vessel) by_flashes(n []f64, u f64, t0 f64, p0 f64) !(f64, f64, int) {
	total := numeric.sum(n)
	z := n.map(it / total)
	mut t, mut lp := t0, math.log(p0)
	for i in 0 .. 25 {
		mut x := [][]f64{}
		for d in [[0.0, 0.0], [1e-4, 0.0], [0.0, 1e-6]] {
			r := flash.pt(k.fl.model, t + d[0], math.exp(lp + d[1]), z)!
			mut a, mut b := 0.0, 0.0
			for ph in r.phases {
				a += ph.fraction * k.fl.props(ph.state).u
				b += ph.fraction * ph.state.molar_volume()
			}
			x << [(a - u / total) / (8.314 * t0), math.log(b * total / k.v)]
		}
		if math.abs(x[0][0]) < 1e-9 && math.abs(x[0][1]) < 1e-9 {
			return t, math.exp(lp), i
		}
		a, b := (x[1][0] - x[0][0]) / 1e-4, (x[2][0] - x[0][0]) / 1e-6
		c, d := (x[1][1] - x[0][1]) / 1e-4, (x[2][1] - x[0][1]) / 1e-6
		det := a * d - b * c
		t -= math.max(-5.0, math.min(5.0, (x[0][0] * d - b * x[0][1]) / det))
		lp -= math.max(-0.3, math.min(0.3, (a * x[0][1] - c * x[0][0]) / det))
	}
	return error('not settled')
}

fn states(only string) ! {
	db := components.load_default()!
	nrtl := db.gamma_phi(['ethanol', 'water'])!.fluid
	c3c4 := db.fluid(.pr, ['propane', 'n-butane'])!
	oil := db.fluid(.pr, ['methane', 'n-hexane', 'water'])!
	cases := [
		Case{'NRTL, narrow boiling', nrtl, [0.3, 0.7], 355.0, 1.013e5, -1.0},
		Case{'pure propane boiling', db.fluid(.pr, ['propane'])!, [1.0], 298.15, 9e5, 0.4},
		Case{'nearly full of liquid', c3c4, [0.5, 0.5], 298.15, 5.74e5, -1.0},
		Case{'full of liquid', c3c4, [0.5, 0.5], 298.15, 1.5e6, -1.0},
		Case{'CPA split', db.cpa(['methanol', 'water'])!.fluid, [0.4, 0.6], 350.0, 1e5, -1.0},
		Case{'three phases', oil, [0.3, 0.3, 0.4], 300.0, 10e5, -1.0},
	]
	for c in cases {
		if !c.name.contains(only) {
			continue
		}
		_, _, _, p0 := at(c, c.t, c.p)!
		for size in [0.1, 1.0, 10.0] {
			// Where it was: size K off and a few per cent in P.
			_, v, phases, p := at(c, c.t, c.p)!
			u, _, _, _ := at(c, c.t, c.p)!
			was_p := p0 * (1.0 + 0.02 * size)
			_, _, old, op := at(c, c.t + size, was_p) or {
				println('${c.name}, ${size} K: no start, ${err.msg()#[..80]}')
				continue
			}
			k := Vessel{c.fl, v}
			from := Held{c.t + size, op, old, 0, 0}
			t0 := time.sys_mono_now()
			mut line := '${c.name}, from ${size} K off, ${old.len} → ${phases.len} phases: '
			if h := k.state(from, c.z, u, false) {
				line += 'amounts ${h.steps} steps, ${h.flashes} flashes, T off ${h.t - c.t:.0e}, P ${h.p / p - 1.0:.0e}, ${h.phases.len} phases, ${f64(time.sys_mono_now() - t0) / 1e6:.2f} ms'
			} else {
				line += 'amounts FAILED (${err.msg()#[..70]})'
			}
			t1 := time.sys_mono_now()
			if t, q, its := k.by_flashes(c.z, u, c.t + size, op) {
				line += '; T and P ${its} steps, T off ${t - c.t:.0e}, P ${q / p - 1.0:.0e}, ${f64(time.sys_mono_now() - t1) / 1e6:.2f} ms'
			} else {
				line += '; T and P FAILED (${err.msg()#[..70]})'
			}
			println(line)
			flush_stdout()
		}
	}
}

// Drum is the paper's tank, for rodas4: y = (U/scale, n).
struct Drum {
	k     Vessel
	draw  f64 // mol/s of vapour
	q     f64 // W
	swing f64 // W
	scale f64
mut:
	last    Held
	calls   int
	steps   int
	flashes int
	made    Held
	at      []f64
}

fn (mut d Drum) hold(y []f64) !Held {
	if d.at == y {
		return d.made
	}
	h := d.k.state(d.last, y[1..], y[0] * d.scale, false)!
	d.calls++
	d.steps += h.steps
	d.flashes += h.flashes
	d.last, d.made = h, h
	d.at = y.clone()
	return h
}

fn vapour(h Held) ?int {
	for i, ph in h.phases {
		if ph.label == .vapor {
			return i
		}
	}
	return none
}

fn (mut d Drum) eval(t f64, y []f64, mut f []f64) ! {
	h := d.hold(y)!
	f[0] = (d.q + d.swing * math.sin(0.01 * t / 60.0)) / d.scale
	for i in 1 .. y.len {
		f[i] = 0.0
	}
	if d.draw > 0.0 {
		ph := h.phases[vapour(h) or { return error('no vapour') }]
		f[0] -= d.draw * ph.h / ph.total / d.scale
		for i in 1 .. y.len {
			f[i] = -d.draw * ph.n[i - 1] / ph.total
		}
	}
}

fn (mut d Drum) jacobian(t f64, y []f64, mut jac []f64, mut dfdt []f64) ! {
	n := y.len
	for i in 0 .. n * n {
		jac[i] = 0.0
	}
	for i in 0 .. n {
		dfdt[i] = 0.0
	}
	dfdt[0] = d.swing * math.cos(0.01 * t / 60.0) * 0.01 / 60.0 / d.scale
	if d.draw == 0.0 {
		return
	}
	h := d.hold(y)!
	k := vapour(h) or { return error('no vapour') }
	ph := h.phases[k]
	dv := phasediff.derivs(h.phases, h.t, h.p, uv, 0.0)!
	nc := n - 1
	for q in 0 .. n {
		// The flash's inputs are n₁…n_c, U, V; y's are U/scale, n₁…n_c.
		col, by := if q < nc { q + 1, 1.0 } else { 0, d.scale }
		mut total := 0.0
		for i in 0 .. nc {
			total += dv.dn[k][i * dv.inputs + q]
		}
		for i in 0 .. nc {
			jac[(i + 1) * n + col] = -d.draw * (dv.dn[k][i * dv.inputs + q] - ph.n[i] / ph.total * total) / ph.total * by
		}
		jac[col] = -d.draw * (dv.dh[k][q] - ph.h / ph.total * total) / ph.total / d.scale * by
	}
}

fn drum(example string, minutes f64, tol f64) ! {
	db := components.load_default()!
	fl := db.fluid(.pr, ['ethane', 'propylene', 'propane', 'isobutane', 'n-butane', 'n-pentane'],
		kij: false
	)!
	z := [0.0108, 0.3608, 0.1465, 0.233, 0.233, 0.0159]
	r := flash.tv(fl.helmholtz()!, 298.15, 4.4232e-3, z)!
	phases := phasediff.of_flash(fl, r, 1000.0)!
	mut u := 0.0
	for ph in phases {
		u += ph.h - r.p * ph.v
	}
	first := Held{r.t, r.p, phases, 0, 0}
	mut d := Drum{
		k:     Vessel{fl, 4.4232}
		draw:  if example == '2' { 0.2 / 60.0 } else { 0.0 }
		q:     if example == '2' { 4000.0 / 60.0 } else { 0.0 }
		swing: if example == '4' { 10000.0 / 60.0 } else { 0.0 }
		scale: 1e6
		last:  first
	}
	mut y := [u / 1e6]
	for x in z {
		y << x * 1000.0
	}
	t0 := time.sys_mono_now()
	s := numeric.rodas4(mut d, 0.0, y, minutes * 60.0, rtol: tol, atol: tol, record: true)!
	ms := f64(time.sys_mono_now() - t0) / 1e6
	calls, steps, flashes := d.calls, d.steps, d.flashes
	mut lo, mut hi, mut was := 1e99, 0.0, phases.len
	for j, tj in s.ts {
		h := d.hold(s.ys[j])!
		lo, hi = math.min(lo, h.p), math.max(hi, h.p)
		if h.phases.len != was && j > 0 {
			println('  ${was} → ${h.phases.len} phases between ${s.ts[j - 1] / 60.0:.2f} and ${tj / 60.0:.2f} min')
			was = h.phases.len
		}
	}
	h := d.hold(s.y)!
	println('example ${example} to ${minutes} min at ${tol}: T ${h.t:.4f} K, P ${h.p / 1e6:.6f} MPa, from ${lo / 1e6:.5f} to ${hi / 1e6:.5f}; ${s.steps} steps, ${s.rejected} rejected, ${calls} states, ${steps} Newton steps, ${flashes} flashes, ${ms:.0f} ms')
}

fn main() {
	if os.args.len > 4 && os.args[1] == 'drum' {
		drum(os.args[2], os.args[3].f64(), os.args[4].f64())!
		return
	}
	if os.args.len > 2 && os.args[1] == 'filling' {
		filling(os.args[2].f64())!
		return
	}
	if os.args.len > 1 && os.args[1] == 'three' {
		three()!
		return
	}
	if os.args.len > 3 && os.args[1] == 'separator' {
		separator(os.args[2].f64(), os.args[3].f64(), if os.args.len > 4 { os.args[4] } else { '' })!
		return
	}
	states(if os.args.len > 2 { os.args[2] } else { '' })!
}
