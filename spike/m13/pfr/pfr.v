// M13 step 0: a PFR's derivatives by its inlet, integrated or differenced.
//
// Integrated: the variational equations dS/dV = J(V)·S, S = I at the inlet,
// along the steps the integrator took, by Radau IIA (two or three stages),
// with J at the stages' states read from the cubic through the step's ends.
// The integrator's own steps and answer aren't touched. Differenced: whole
// integrations again, each inlet number moved.
//
//     v -cc gcc -cflags -O2 -o pfr.exe spike/m13/pfr && ./pfr.exe FILE isothermal|adiabatic [REFERENCE]
//
// REFERENCE is the tolerance both ways are held to each other at, 1e-12.
//
// It's run from the repository root. Not part of the simulator: it writes a
// PFR's equations again (reactors/pfr.v), since those are private there.
module main

import expr
import flowsheet
import kinetics
import math
import numeric
import os
import reactors
import thermo
import time
import transport

struct Tube {
	r     reactors.Pfr
	fl    thermo.Fluid
	n     int
	has_t bool
	has_p bool
	t0    f64
	p0    f64
	area  f64
	mw    []f64
	rates []int
	scale []f64
	nu    [][]f64
mut:
	work      &thermo.CubicWork
	pt        kinetics.Point
	buf       expr.Buffer
	out       []f64
	g         []f64
	d         []f64
	y         []f64
	phi       []f64
	flows     []f64
	z         f64
	vol       f64
	total     f64
	wilke     transport.WilkeAt
	f1        []f64
	f2        []f64
	y1        []f64
	jacobians int
	evals     int
	// whole takes every row of the Jacobian by differences, φ and Z moving
	// with the state: reactors' own holds them, in the rates' rows.
	whole bool
}

fn new_tube(r reactors.Pfr, fl thermo.Fluid, inlet flowsheet.Stream, has_t bool) !Tube {
	n := r.k.species.len
	mut rates, mut scale := []int{}, []f64{}
	mut nu := [][]f64{}
	for i in r.reactions {
		j := r.k.rated.index(i)
		law := r.k.laws[j]
		per := match law {
			kinetics.PowerLaw { law.per }
			kinetics.Lhhw { law.per }
			kinetics.EleyRideal { law.per }
			kinetics.Expression { law.per }
		}
		mut row := []f64{len: n}
		for q, sp in r.k.reactions[i].species {
			row[sp] = r.k.reactions[i].nu[q]
		}
		rates << j
		scale << if per == .mass { r.catalyst.loading } else { 1.0 }
		nu << row
	}
	model := fl.helmholtz()!
	cubic := if model is thermo.Cubic { model } else { return error('a cubic alone') }
	has_p := r.drop == .ergun
	m := n + int(has_t) + int(has_p)
	mut wilke := transport.WilkeAt{}
	if v := r.viscosity {
		if v is transport.Wilke {
			wilke = v.room()
		}
	}
	return Tube{
		r:     r
		fl:    fl
		n:     n
		has_t: has_t
		has_p: has_p
		t0:    inlet.t
		p0:    inlet.p
		area:  if r.length > 0 { r.volume / r.length } else { 0.0 }
		mw:    fl.model.components().map(it.mw)
		rates: rates
		scale: scale
		nu:    nu
		work:  cubic.work()
		pt:    r.k.point()
		buf:   r.k.buffer()
		out:   []f64{len: r.k.rates.len}
		g:     []f64{len: r.k.rates.len * r.k.tape.inputs}
		d:     []f64{len: r.k.rates.len * (2 + n)}
		y:     []f64{len: n}
		phi:   []f64{len: n}
		flows: []f64{len: n}
		wilke: wilke
		f1:    []f64{len: m}
		f2:    []f64{len: m}
		y1:    []f64{len: m}
	}
}

fn (o Tube) tp(y []f64) (f64, f64) {
	return if o.has_t { y[o.n] } else { o.t0 }, if o.has_p {
		y[o.n + int(o.has_t)]
	} else {
		o.p0
	}
}

fn (mut o Tube) state(y []f64) !kinetics.State {
	t, p := o.tp(y)
	if !(t > 0) || !(p > 0) {
		return error('no state at ${t} K and ${p} Pa')
	}
	o.total = 0
	for i in 0 .. o.n {
		o.flows[i] = math.max(y[i], 0)
		o.total += o.flows[i]
	}
	for i in 0 .. o.n {
		o.y[i] = o.flows[i] / o.total
	}
	ws := o.work.solve_tp(t, p, o.flows, .vapor)!
	for i, l in o.work.ln_phi {
		o.phi[i] = math.exp(l)
	}
	o.z, o.vol = ws.z, ws.v
	return kinetics.State{
		t:   t
		p:   p
		y:   o.y
		phi: o.phi
		z:   o.z
	}
}

fn (mut o Tube) eval(_ f64, y []f64, mut f []f64) ! {
	o.evals++
	st := o.state(y)!
	o.r.k.fill(st, mut o.pt)!
	o.r.k.rates(&o.pt, mut o.buf, mut o.out)
	for i in 0 .. o.n {
		f[i] = 0
	}
	for q, j in o.rates {
		for i, v in o.nu[q] {
			f[i] += v * o.scale[q] * o.out[j]
		}
	}
	mut dpdv := 0.0
	if o.has_p {
		mut mu := 0.0
		visc := o.r.viscosity or { return error('no viscosity') }
		if visc is transport.Wilke {
			visc.at(st.t, mut o.wilke)!
			mu = visc.mixed(o.wilke, o.y)
		}
		mut mass := 0.0
		for i in 0 .. o.n {
			mass += o.flows[i] * o.mw[i]
		}
		c := o.r.catalyst
		rho, u := mass / o.vol, o.vol / o.area
		e3 := c.void * c.void * c.void
		dpdv = -(150 * mu * (1 - c.void) * (1 - c.void) * u / (e3 * c.diameter * c.diameter) +
			1.75 * rho * (1 - c.void) * u * u / (e3 * c.diameter)) / o.area
		f[o.n + int(o.has_t)] = dpdv
	}
	if o.has_t {
		s := thermo.State{
			t:      st.t
			p:      st.p
			n:      o.flows
			v:      o.vol
			z:      o.z
			ln_phi: o.work.ln_phi
		}
		props := o.fl.props(s)
		lp := o.fl.model.ln_phi_derivs(s)!
		mut absorbed := 0.0
		for i in 0 .. o.n {
			g := o.fl.ideal[i]
			dhf := g.dhf or { return error('no heat of formation') }
			absorbed += (dhf + g.cp.int_cp(thermo.t_ref, st.t) - thermo.r_gas * st.t * st.t * lp.dt[i]) * f[i]
		}
		f[o.n] = (-absorbed + props.cp * props.mu_jt * dpdv) / props.cp
	}
}

fn (mut o Tube) jacobian(v f64, y []f64, mut jac []f64, mut dfdt []f64) ! {
	o.jacobians++
	n, m := o.n, y.len
	st := o.state(y)!
	total := o.total
	o.r.k.fill(st, mut o.pt)!
	o.r.k.jacobian(st, &o.pt, mut o.buf, mut o.g, mut o.d)
	for i in 0 .. m * m {
		jac[i] = 0
	}
	for i in 0 .. m {
		dfdt[i] = 0
	}
	for q, j in o.rates {
		row := j * (2 + n)
		mut mean := 0.0
		for l in 0 .. n {
			mean += o.d[row + 2 + l] * o.y[l]
		}
		for i, nu in o.nu[q] {
			c := nu * o.scale[q]
			for k in 0 .. n {
				jac[i * m + k] += c * (o.d[row + 2 + k] - mean) / total
			}
			if o.has_t {
				jac[i * m + n] += c * o.d[row]
			}
			if o.has_p {
				jac[i * m + n + int(o.has_t)] += c * o.d[row + 1]
			}
		}
	}
	from := if o.whole { 0 } else { n }
	if from < m {
		for k in 0 .. m {
			h := 6e-6 * math.max(math.abs(y[k]), if k < n { 1e-6 * total } else { 1.0 })
			for i in 0 .. m {
				o.y1[i] = y[i]
			}
			o.y1[k] = y[k] + h
			o.eval(v, o.y1, mut o.f1)!
			o.y1[k] = y[k] - h
			o.eval(v, o.y1, mut o.f2)!
			for i in from .. m {
				jac[i * m + k] = (o.f1[i] - o.f2[i]) / (2 * h)
			}
		}
	}
}

fn (mut o Tube) solve(y0 []f64, rtol f64) !numeric.OdeSolution {
	mut total := 0.0
	for i in 0 .. o.n {
		total += y0[i]
	}
	mut atols := []f64{len: o.n, init: 1e-6 * rtol * total}
	for k in o.n .. y0.len {
		atols << rtol * y0[k]
	}
	return numeric.rodas4(mut o, 0, y0, o.r.volume,
		rtol:   rtol
		atols:  atols
		record: true
	)
}

const s6 = math.sqrt(6.0)
const two_c = [1.0 / 3, 1.0]
const two_a = [5.0 / 12, -1.0 / 12, 0.75, 0.25]
const three_c = [(4 - s6) / 10, (4 + s6) / 10, 1.0]
const three_a = [(88 - 7 * s6) / 360, (296 - 169 * s6) / 1800, (-2 + 3 * s6) / 225,
	(296 + 169 * s6) / 1800, (88 + 7 * s6) / 360, (-2 - 3 * s6) / 225, (16 - s6) / 36, (16 + s6) / 36,
	1.0 / 9]

// along integrates S over the steps of a solution, by Radau IIA.
fn (mut o Tube) along(sol numeric.OdeSolution, stages int) ![]f64 {
	c := if stages == 2 { two_c } else { three_c }
	a := if stages == 2 { two_a } else { three_a }
	m := sol.y.len
	w := stages * m
	mut s := []f64{len: m * m}
	for i in 0 .. m {
		s[i * m + i] = 1
	}
	mut f0, mut f1 := []f64{len: m}, []f64{len: m}
	mut y := []f64{len: m}
	mut jac, mut skip := []f64{len: m * m}, []f64{len: m}
	mut mat := []f64{len: w * w}
	mut rhs, mut x := []f64{len: w}, []f64{len: w}
	o.eval(0, sol.ys[0], mut f0)!
	for q in 1 .. sol.ts.len {
		h := sol.ts[q] - sol.ts[q - 1]
		a0, a1 := sol.ys[q - 1], sol.ys[q]
		o.eval(0, a1, mut f1)!
		for i in 0 .. w * w {
			mat[i] = 0
		}
		for j in 0 .. stages {
			th := c[j]
			// The cubic through both ends and their slopes.
			for i in 0 .. m {
				y[i] = if th == 1 {
					a1[i]
				} else {
					(1 - th) * a0[i] + th * a1[i] + th * (th - 1) * ((1 - 2 * th) * (a1[i] - a0[i]) +
						(th - 1) * h * f0[i] + th * h * f1[i])
				}
			}
			o.jacobian(0, y, mut jac, mut skip)!
			for i in 0 .. stages {
				e := h * a[i * stages + j]
				for r in 0 .. m {
					for k in 0 .. m {
						mat[(i * m + r) * w + j * m + k] = -e * jac[r * m + k]
					}
				}
			}
		}
		for i in 0 .. w {
			mat[i * w + i] += 1
		}
		lu := numeric.lu_factor(mat, w)!
		for k in 0 .. m {
			for i in 0 .. w {
				rhs[i] = s[(i % m) * m + k]
			}
			lu.solve_into(rhs, mut x)!
			for i in 0 .. m {
				s[i * m + k] = x[(stages - 1) * m + i]
			}
		}
		for i in 0 .. m {
			f0[i] = f1[i]
		}
	}
	return s
}

// differenced is S by whole integrations: central, Richardson's if asked,
// and forward where a flow is zero.
fn (mut o Tube) differenced(y0 []f64, scale []f64, rtol f64, step f64, richardson bool) ![]f64 {
	m := y0.len
	mut s := []f64{len: m * m}
	base := o.solve(y0, rtol)!.y.clone()
	for k in 0 .. m {
		h := step * scale[k]
		one := o.column(y0, base, k, h, rtol)!
		two := if richardson { o.column(y0, base, k, h / 2, rtol)! } else { one }
		for i in 0 .. m {
			s[i * m + k] = if richardson { (4 * two[i] - one[i]) / 3 } else { one[i] }
		}
	}
	return s
}

fn (mut o Tube) column(y0 []f64, base []f64, k int, h f64, rtol f64) ![]f64 {
	mut y := y0.clone()
	y[k] = y0[k] + h
	up := o.solve(y, rtol)!.y.clone()
	if y0[k] > h {
		y[k] = y0[k] - h
		down := o.solve(y, rtol)!.y.clone()
		return []f64{len: y0.len, init: (up[index] - down[index]) / (2 * h)}
	}
	y[k] = y0[k] + 2 * h
	far := o.solve(y, rtol)!.y.clone()
	return []f64{len: y0.len, init: (4 * up[index] - far[index] - 3 * base[index]) / (2 * h)}
}

fn worst(a []f64, b []f64, scale []f64) f64 {
	m := scale.len
	mut w := 0.0
	for i in 0 .. m {
		for k in 0 .. m {
			w = math.max(w, math.abs(a[i * m + k] - b[i * m + k]) * scale[k] / scale[i])
		}
	}
	return w
}

fn timed(f fn () !) !f64 {
	mut best := math.inf(1)
	t0 := time.sys_mono_now()
	for k := 0; k < 3 || (k < 30 && time.sys_mono_now() - t0 < 1_000_000_000); k++ {
		a := time.sys_mono_now()
		f()!
		best = math.min(best, f64(time.sys_mono_now() - a) / 1e6)
	}
	return best
}

fn study(file string, hot bool, tight f64) ! {
	l := flowsheet.load(file, makers: reactors.makers())!
	r := l.solve()!
	for p in l.sheet.units {
		u := p.unit
		if u is reactors.Pfr {
			inlet := r.streams[p.inlets[0]] or { return error('no inlet') }
			mut o := new_tube(u, p.fluid or { l.fluid }, inlet, hot)!
			mut y0 := inlet.flows.clone()
			mut scale := []f64{len: o.n, init: inlet.total()}
			if o.has_t {
				y0 << inlet.t
				scale << inlet.t
			}
			if o.has_p {
				y0 << inlet.p
				scale << inlet.p
			}
			name := '${os.file_name(file)} ${u.name}, ${if hot { 'adiabatic' } else { 'isothermal' }}'
			sol := o.solve(y0, u.rtol)!
			base := timed(fn [mut o, y0, u] () ! {
				o.solve(y0, u.rtol)!
			})!
			// The reference: both ways at a tight tolerance, against each other.
			o.whole = true
			fine := o.solve(y0, tight)!
			truth := o.along(fine, 3)!
			check := o.differenced(y0, scale, tight, 1e-3, true)!
			println('${name}: ${y0.len} unknowns, ${sol.steps} steps at ${u.rtol}, ${fine.steps} at ${tight}, ${base:.2f} ms; the reference against differences ${worst(truth, check, scale):.1e}')
			for whole in [false, true] {
				o.whole = whole
				for stages in [2, 3] {
					s := o.along(sol, stages)!
					ms := timed(fn [mut o, sol, stages] () ! {
						o.along(sol, stages)!
					})!
					println('   integrated, ${stages} stages, ${if whole {
						'whole'
					} else {
						'φ and Z held'
					}}: off ${worst(s, truth, scale):.1e}, ${ms / base:.2f} solves')
				}
			}
			// On the steps a tighter solve takes.
			for rtol in [1e-9, 1e-10] {
				t := o.solve(y0, rtol)!
				println('   integrated, 3 stages, on ${t.steps} steps at ${rtol}: off ${worst(o.along(t, 3)!, truth, scale):.1e}')
			}
			o.whole = false
			for step in [1e-3, 1e-4, 1e-5] {
				s := o.differenced(y0, scale, u.rtol, step, false)!
				ms := timed(fn [mut o, y0, scale, u, step] () ! {
					o.differenced(y0, scale, u.rtol, step, false)!
				})!
				println('   differenced, steps of ${step:.0e}: off ${worst(s, truth, scale):.1e}, ${ms / base:.2f} solves')
			}
		}
	}
}

fn main() {
	file, hot := os.args[1], os.args[2] == 'adiabatic'
	tight := if os.args.len > 3 { os.args[3].f64() } else { 1e-12 }
	study(file, hot, tight) or { println('${os.file_name(file)}: ${err.msg()}') }
}
