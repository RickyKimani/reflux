module main

import components
import flash
import math
import numeric
import os
import spike.m13.phasediff
import thermo
import time

// A separator with its pressure and its level controlled (D18, D20 to D22):
// an upright drum fed at a given state, its gas through one valve and its
// liquid through another, each valve moved by a controller in the ISA
// standard form. The set point and the feed's flow change at given instants,
// where the integrator stops and starts afresh.
//
//     vessel separator MINUTES TOLERANCE [JSON]

// Valve is IEC 60534's, with a linear characteristic: flow in kg/h, pressure
// in bar and density in kg/m³ with Kv.
struct Valve {
	kv  f64
	out f64 // Pa downstream
	xt  f64 = 0.7
	fl  f64 = 0.9
	f_f f64 = 0.9 // the liquid's critical pressure ratio factor, near enough
}

// gas is mol/s through the valve, at M kg/mol.
fn (v Valve) gas(open f64, t f64, p f64, z f64, m f64) f64 {
	x := math.max((p - v.out) / p, 0.0)
	lim := math.min(x, v.xt) // Fγ taken as 1
	y := 1.0 - lim / (3.0 * v.xt)
	kgh := 94.8 * v.kv * open * p / 1e5 * y * math.sqrt(lim * m * 1e3 / (t * z))
	return kgh / 3600.0 / m
}

// liquid is mol/s: at its bubble point, so ΔP counts no further than
// FL²·P(1 − FF), where it chokes.
fn (v Valve) liquid(open f64, p f64, rho f64, m f64) f64 {
	dp := math.min(math.max(p - v.out, 0.0), v.fl * v.fl * p * (1.0 - v.f_f))
	return 31.6 * v.kv * open * math.sqrt(dp / 1e5 * rho) / 3600.0 / m
}

// Pid is u = u₀ + Kc·(e + ∫e dt/Ti), e the measurement's excess over its set
// point: both valves here open as what they hold rises.
struct Pid {
	kc   f64
	ti   f64
	u0   f64
	span f64
mut:
	set f64
}

fn (c Pid) open(pv f64, integral f64) (f64, f64) {
	e := (pv - c.set) / c.span
	u := c.u0 + c.kc * (e + integral / c.ti)
	held := math.min(math.max(u, 0.0), 1.0)
	// The integral stops while the valve is at a limit and the error would
	// push it further.
	return held, if held == u || (u - held) * e < 0 { e } else { 0.0 }
}

struct Separator {
	k      Vessel
	z      []f64
	h_feed f64 // J/mol
	gas    Valve
	liquid Valve
	mw     []f64
	scale  f64
mut:
	feed  f64 // mol/s
	pc    Pid
	lc    Pid
	last  Held
	at    []f64
	made  Held
	calls int
}

struct Read {
	t        f64
	p        f64
	level    f64
	gas      f64
	liquid   f64
	open_gas f64
	open_liq f64
	phases   int
}

fn (mut d Separator) read(y []f64) !(Held, Read, f64, f64) {
	nc := d.z.len
	h := if d.at == y {
		d.made
	} else {
		got := d.k.state(d.last, y[1..nc + 1], y[0] * d.scale, false)!
		d.calls++
		got
	}
	d.last, d.made, d.at = h, h, y.clone()
	mut v_l := 0.0
	for ph in h.phases {
		if ph.label != .vapor {
			v_l += ph.v
		}
	}
	level := v_l / d.k.v
	open_gas, ep := d.pc.open(h.p, y[nc + 1])
	open_liq, el := d.lc.open(level, y[nc + 2])
	mut out := [0.0, 0.0]
	for ph in h.phases {
		m := numeric.sum([]f64{len: nc, init: ph.n[index] * d.mw[index]}) / ph.total
		if ph.label == .vapor {
			zz := h.p * ph.v / (ph.total * thermo.r_gas * h.t)
			out[0] = d.gas.gas(open_gas, h.t, h.p, zz, m)
		} else {
			out[1] = d.liquid.liquid(open_liq, h.p, m * ph.total / ph.v, m)
		}
	}
	return h, Read{h.t, h.p, level, out[0], out[1], open_gas, open_liq, h.phases.len}, ep, el
}

fn (mut d Separator) eval(_ f64, y []f64, mut f []f64) ! {
	h, r, ep, el := d.read(y)!
	nc := d.z.len
	f[0] = d.feed * d.h_feed / d.scale
	for i in 0 .. nc {
		f[i + 1] = d.feed * d.z[i]
	}
	for ph in h.phases {
		w := if ph.label == .vapor { r.gas } else { r.liquid }
		f[0] -= w * ph.h / ph.total / d.scale
		for i in 0 .. nc {
			f[i + 1] -= w * ph.n[i] / ph.total
		}
	}
	f[nc + 1] = ep
	f[nc + 2] = el
}

// jacobian by central differences: right for a spike, whose question here is
// the run and not its cost.
fn (mut d Separator) jacobian(t f64, y []f64, mut jac []f64, mut dfdt []f64) ! {
	n := y.len
	mut up, mut down := []f64{len: n}, []f64{len: n}
	mut w := y.clone()
	for k in 0 .. n {
		h := 1e-5 * math.max(math.abs(y[k]), 0.1)
		w[k] = y[k] + h
		d.eval(t, w, mut up)!
		w[k] = y[k] - h
		d.eval(t, w, mut down)!
		w[k] = y[k]
		for i in 0 .. n {
			jac[i * n + k] = (up[i] - down[i]) / (2.0 * h)
		}
		dfdt[k] = 0.0
	}
}

fn separator(minutes f64, tol f64, json string) ! {
	db := components.load_default()!
	fl := db.fluid(.pr, ['methane', 'ethane', 'propane', 'n-butane', 'n-pentane'])!
	z := [0.7, 0.1, 0.08, 0.07, 0.05]
	mw := fl.model.components().map(it.mw)
	t0, p0, feed, volume, level := 260.0, 30e5, 100.0, 4.0, 0.5
	r := flash.pt(fl.model, t0, p0, z)!
	shares := phasediff.of_flash(fl, r, 1.0)!
	mut h_feed := 0.0
	mut phases := []phasediff.Eval{}
	mut n, mut u := []f64{len: z.len}, 0.0
	mut flows, mut rho, mut mm := [0.0, 0.0], [0.0, 0.0], [0.0, 0.0]
	mut zz := 0.0
	for ph in shares {
		h_feed += ph.h
		k := if ph.label == .vapor { 0 } else { 1 }
		amount := (if k == 0 { 1.0 - level } else { level }) * volume / ph.v
		phases << phasediff.evaluate(fl, r.t, r.p, ph.n.map(it * amount), if k == 0 {
			thermo.Root.vapor
		} else {
			thermo.Root.liquid
		}, ph.label)!
		for i in 0 .. z.len {
			n[i] += ph.n[i] * amount
			mm[k] += ph.n[i] * mw[i] / ph.total
		}
		u += (ph.h - r.p * ph.v) * amount
		flows[k] = ph.total * feed
		rho[k] = mm[k] * ph.total / ph.v
		if k == 0 {
			zz = r.p * ph.v / (ph.total * thermo.r_gas * r.t)
		}
	}
	// Each valve is sized to pass the steady flow half open (D20).
	mut gas := Valve{ kv: 1, out: 20e5 }
	gas = Valve{ kv: flows[0] / gas.gas(0.5, r.t, r.p, zz, mm[0]), out: 20e5 }
	mut liquid := Valve{ kv: 1, out: 5e5 }
	liquid = Valve{ kv: flows[1] / liquid.liquid(0.5, r.p, rho[1], mm[1]), out: 5e5 }
	mut d := Separator{
		k:      Vessel{fl, volume}
		z:      z
		h_feed: h_feed
		gas:    gas
		liquid: liquid
		mw:     mw
		scale:  1e6
		feed:   feed
		pc:     Pid{ kc: 4.0, ti: 60.0, u0: 0.5, span: 50e5, set: p0 }
		lc:     Pid{ kc: 2.0, ti: 300.0, u0: 0.5, span: 1.0, set: level }
		last:   Held{r.t, r.p, phases, 0, 0}
	}
	mut y := [u / d.scale]
	y << n
	y << [0.0, 0.0]
	mut f := []f64{len: y.len}
	d.eval(0, y, mut f)!
	println('steady at the start: ${f.map('${it:.1e}').join(' ')}; Kv ${gas.kv:.2f} and ${liquid.kv:.2f}; ${flows[0]:.3f} mol/s of gas, ${flows[1]:.3f} of liquid')
	stops := [0.0, 3.0, 12.0, minutes]
	clock := time.sys_mono_now()
	mut steps, mut rejected := 0, 0
	mut rows := []string{}
	for q in 0 .. 3 {
		match q {
			1 { d.pc.set = 27e5 }
			2 { d.feed = 1.2 * feed }
			else {}
		}
		s := numeric.rodas4(mut d, stops[q] * 60.0, y, stops[q + 1] * 60.0,
			rtol:   tol
			atol:   tol
			record: true
		)!
		steps += s.steps
		rejected += s.rejected
		if json != '' {
			mut a, mut b := []f64{len: y.len}, []f64{len: y.len}
			for j in 1 .. s.ts.len {
				h := s.ts[j] - s.ts[j - 1]
				d.eval(0, s.ys[j - 1], mut a)!
				d.eval(0, s.ys[j], mut b)!
				for at_s := math.ceil(s.ts[j - 1] / 5.0) * 5.0; at_s < s.ts[j]; at_s += 5.0 {
					th := (at_s - s.ts[j - 1]) / h
					w := []f64{len: y.len, init: (1 - th) * s.ys[j - 1][index] + th * s.ys[j][index] +
						th * (th - 1) * ((1 - 2 * th) * (s.ys[j][index] - s.ys[j - 1][index]) +
							(th - 1) * h * a[index] + th * h * b[index])}
					_, x, _, _ := d.read(w)!
					rows << '[${at_s}, ${x.p / 1e5:.5f}, ${x.level:.6f}, ${x.t:.4f}, ${x.gas:.4f}, ${x.liquid:.4f}, ${x.open_gas:.5f}, ${x.open_liq:.5f}, ${d.feed}]'
				}
			}
		}
		y = s.y.clone()
		_, x, _, _ := d.read(y)!
		println('${stops[q + 1]:.0f} min: P ${x.p / 1e5:.6f} bar, level ${x.level:.6f}, T ${x.t:.5f} K, gas ${x.gas:.4f} and liquid ${x.liquid:.4f} mol/s, valves ${x.open_gas:.4f} and ${x.open_liq:.4f}, ${x.phases} phases')
	}
	println('at ${tol}: ${steps} steps, ${rejected} rejected, ${d.calls} states, ${f64(time.sys_mono_now() - clock) / 1e6:.0f} ms')
	if json != '' {
		os.write_file(json, '{"columns": ["s", "bar", "level", "K", "gas", "liquid", "gas valve", "liquid valve", "feed"], "rows": [\n${rows.join(',\n')}\n]}\n')!
	}
}
