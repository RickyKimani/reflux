// M13 step 0: Newton on a recycle's tears with exact derivatives, carried
// through the units by the chain rule (D2, D5, D6). A unit without its own
// derivatives here is differenced alone. Each stream's tangent is d(n₁…n_c,
// P, F·h)/dx, x being the tears (n₁…n_c, P, h) as the solver has them.
//
//     v -prod -cc gcc run spike/m13/chain FILE...
//     v -prod -cc gcc run spike/m13/chain --sweep FILE KEY FROM TO POINTS
//
// The second solves the file at each value of one input, for what a phase's
// edge does to Newton. It's run from the repository root. Not part of the
// simulator.
module main

import columns
import flash
import flowsheet
import math
import numeric
import os
import reactors
import spike.m13.phasediff { Spec }
import thermo
import time

struct Run {
	l  flowsheet.Loaded
	nc int
mut:
	have     map[string]flowsheet.Stream
	tans     map[string][]f64
	outcomes map[int]flowsheet.Outcome
	m        int
	passes   int
	halved   int
	alone    map[string]int // units differenced alone, by type
	ns_pass  i64
	ns_tan   i64
}

fn (r Run) fluid(i int) thermo.Fluid {
	return r.l.sheet.units[i].fluid or { r.l.fluid }
}

fn (r Run) maker_fluid(stream string) thermo.Fluid {
	for i, p in r.l.sheet.units {
		if stream in p.outlets {
			return r.fluid(i)
		}
	}
	return r.l.fluid
}

// split is a stream's phases and their tangents, from (n, P, H)'s.
struct Split {
	phases []phasediff.Eval
	d      phasediff.Derivs
	tan    []f64 // of the flash's inputs
	m      int
}

// flashed takes a flash with its inputs' tangents: rows n, then the two
// specifications.
fn flashed(fl thermo.Fluid, res flash.FlashResult, total f64, specs [2]Spec, tan []f64, m int) !Split {
	phases := phasediff.of_flash(fl, res, total)!
	return Split{
		phases: phases
		d:      phasediff.derivs(phases, res.t, res.p, specs, res.beta)!
		tan:    tan
		m:      m
	}
}

// chain is a row of the flash's derivatives times its inputs' tangents.
fn (s Split) chain(row []f64) []f64 {
	mut out := []f64{len: s.m}
	for q in 0 .. s.d.inputs {
		if row[q] == 0.0 {
			continue
		}
		for j in 0 .. s.m {
			out[j] += row[q] * s.tan[q * s.m + j]
		}
	}
	return out
}

fn (s Split) sum(rows [][]f64) []f64 {
	mut out := []f64{len: s.m}
	for row in rows {
		for j, x in s.chain(row) {
			out[j] += x
		}
	}
	return out
}

// phase is phase k's own stream tangent.
fn (s Split) phase(k int, nc int, dp []f64) []f64 {
	mut out := []f64{cap: (nc + 2) * s.m}
	for i in 0 .. nc {
		out << s.chain(s.d.dn[k][i * s.d.inputs..(i + 1) * s.d.inputs])
	}
	out << dp
	out << s.chain(s.d.dh[k])
	return out
}

fn (r Run) row(t []f64, i int) []f64 {
	return t[i * r.m..(i + 1) * r.m]
}

// tangents are a calculated unit's outlets', from its inlets'.
fn (mut r Run) tangents(i int) ![][]f64 {
	p := r.l.sheet.units[i]
	fl := r.fluid(i)
	nc, m := r.nc, r.m
	ins := p.inlets.map(r.have[it])
	tins := p.inlets.map(r.tans[it])
	out := r.outcomes[i]
	u := p.unit
	match u {
		flowsheet.Mixer {
			return [r.blended(ins, tins, u.outlet_p)]
		}
		flowsheet.FlashDrum {
			return r.drum(fl, r.blended(ins, tins, u.outlet_p), u.mode == .duty, out)!
		}
		flowsheet.Splitter {
			total := ins[0].total()
			mut outs := [][]f64{}
			for k, s in out.outlets {
				f := if u.by_flow < 0 { u.fractions[k] } else { s.total() / total }
				mut t := tins[0].map(it * f)
				if u.by_flow >= 0 {
					// f = flow/F for the outlet given, one less that for the other.
					sign := if k == u.by_flow { -1.0 } else { 1.0 }
					for j in 0 .. m {
						mut df := 0.0
						for c in 0 .. nc {
							df += tins[0][c * m + j]
						}
						df *= sign * u.flow / (total * total)
						for c in 0 .. nc {
							t[c * m + j] += df * ins[0].flows[c]
						}
						t[(nc + 1) * m + j] += df * total * ins[0].h
					}
				}
				for j in 0 .. m {
					t[nc * m + j] = tins[0][nc * m + j]
				}
				outs << t
			}
			return outs
		}
		flowsheet.Valve {
			mut t := tins[0].clone()
			if u.mode == .outlet_p {
				for j in 0 .. m {
					t[nc * m + j] = 0.0
				}
			}
			return [t]
		}
		flowsheet.Heater {
			mut t := tins[0].clone()
			if u.mode == .duty {
				return [t]
			}
			mut specs := [Spec.p, .t]!
			for j in 0 .. m {
				t[(nc + 1) * m + j] = 0.0
			}
			if u.mode == .delta_t {
				s := flashed(fl, ins[0].result, ins[0].total(), [Spec.p, .h]!, tins[0], m)!
				for j, x in s.chain(s.d.dt) {
					t[(nc + 1) * m + j] = x
				}
			} else if u.mode == .outlet_vapour_fraction {
				specs = [Spec.p, .beta]!
			}
			s := flashed(fl, out.outlets[0].result, ins[0].total(), specs, t, m)!
			for j, x in s.sum(s.d.dh) {
				t[(nc + 1) * m + j] = x
			}
			return [t]
		}
		flowsheet.Pump {
			s := flashed(fl, ins[0].result, ins[0].total(), [Spec.p, .h]!, tins[0], m)!
			mut t := tins[0].clone()
			p2, p1 := out.outlets[0].p, ins[0].p
			vol := ins[0].total() * ins[0].v
			dv := s.sum(s.d.dv)
			for j in 0 .. m {
				dp1 := tins[0][nc * m + j]
				dp2 := if u.mode == .outlet_p { 0.0 } else { dp1 }
				t[nc * m + j] = dp2
				t[(nc + 1) * m + j] += (dv[j] * (p2 - p1) + vol * (dp2 - dp1)) / u.efficiency
			}
			return [t]
		}
		flowsheet.Compressor {
			return [r.machine(fl, ins[0], tins[0], out.outlets[0].p, u.mode == .outlet_p,
				1.0 / u.efficiency)!]
		}
		flowsheet.Expander {
			return [r.machine(fl, ins[0], tins[0], out.outlets[0].p, u.mode == .outlet_p,
				u.efficiency)!]
		}
		else {
			return r.differenced(i, ins, tins, out)!
		}
	}
}

// blended is the inlets' tangents added, at the pressure given or the lowest
// inlet's.
fn (r Run) blended(ins []flowsheet.Stream, tins [][]f64, given f64) []f64 {
	nc, m := r.nc, r.m
	mut t := []f64{len: (nc + 2) * m}
	mut lowest, mut at := math.inf(1), -1
	for k, s in ins {
		if s.total() == 0.0 {
			continue
		}
		// Two inlets at the lowest P are an edge: raised, a recycle's gives way
		// to the feed's, so the tangent is that of the inlet that moves least.
		// Its own would close a loop with no pressure drop at any P below.
		tie := at >= 0 && math.abs(s.p - lowest) <= 1e-12 * lowest
		if (!tie && s.p < lowest) || (tie && moves(tins[k], nc, m) < moves(tins[at], nc, m)) {
			lowest, at = s.p, k
		}
		for j, x in tins[k] {
			t[j] += x
		}
	}
	for j in 0 .. m {
		t[nc * m + j] = if given > 0.0 { 0.0 } else { tins[at][nc * m + j] }
	}
	return t
}

// moves is how much a stream's P answers to the tears.
fn moves(t []f64, nc int, m int) f64 {
	mut out := 0.0
	for x in t[nc * m..(nc + 1) * m] {
		out += math.abs(x)
	}
	return out
}

// drum is a flash drum's two outlets' tangents from its blend's.
fn (r Run) drum(fl thermo.Fluid, blend []f64, duty bool, out flowsheet.Outcome) ![][]f64 {
	nc, m := r.nc, r.m
	mut t := blend.clone()
	vapour, liquid := out.outlets[0], out.outlets[1]
	total := vapour.total() + liquid.total()
	zero := []f64{len: (nc + 2) * m}
	if vapour.total() == 0.0 && duty {
		return [zero, t]
	}
	if liquid.total() == 0.0 && duty {
		return [t, zero]
	}
	res := flash.FlashResult{
		...if vapour.total() > 0.0 { vapour.result } else { liquid.result }
		beta:   vapour.total() / total
		phases: merged(out.outlets, total)
	}
	mut specs := [Spec.p, .h]!
	if !duty {
		specs = [Spec.p, .t]!
		for j in 0 .. m {
			t[(nc + 1) * m + j] = 0.0
		}
	}
	s := flashed(fl, res, total, specs, t, m)!
	dp := t[nc * m..(nc + 1) * m].clone()
	mut vap, mut liq := zero.clone(), zero.clone()
	for k, ph in s.phases {
		own := s.phase(k, nc, dp)
		for j, x in own {
			if ph.label == .vapor {
				vap[j] += x
			} else {
				liq[j] += x
			}
		}
	}
	for j in 0 .. m {
		vap[nc * m + j] = dp[j]
		liq[nc * m + j] = dp[j]
	}
	return [vap, liq]
}

// machine is a compressor's or an expander's outlet's tangent, share being
// what of the isentropic change it makes. dH = T·dS + V·dP + Σμ·dn at
// equilibrium, whatever the phases, so neither end needs its flash's
// derivatives.
fn (r Run) machine(fl thermo.Fluid, a flowsheet.Stream, tin []f64, p2 f64, fixed bool, share f64) ![]f64 {
	nc, m := r.nc, r.m
	total := a.total()
	ps := flash.ps(fl, p2, a.s, a.result.z, estimate: a.t)!
	one := phasediff.of_flash(fl, a.result, total)![0]
	two := phasediff.of_flash(fl, ps, total)!
	mut v2 := 0.0
	for ph in two {
		v2 += ph.v
	}
	mut t := tin.clone()
	for j in 0 .. m {
		dp1, dh1 := tin[nc * m + j], tin[(nc + 1) * m + j]
		dp2 := if fixed { 0.0 } else { dp1 }
		mut ds := dh1 - total * a.v * dp1
		mut dh2 := v2 * dp2
		for c in 0 .. nc {
			if a.flows[c] > 0.0 {
				ds -= one.mu[c] * tin[c * m + j]
				dh2 += two[0].mu[c] * tin[c * m + j]
			}
		}
		dh2 += ps.t * ds / a.t
		t[nc * m + j] = dp2
		t[(nc + 1) * m + j] = dh1 + share * (dh2 - dh1)
	}
	return t
}

// merged is a drum's phases again, from its two outlets.
fn merged(outs []flowsheet.Stream, total f64) []flash.Phase {
	mut out := []flash.Phase{}
	for s in outs {
		f := s.total() / total
		for ph in s.result.phases {
			if ph.fraction > 0.0 && f > 0.0 {
				out << flash.Phase{
					...ph
					fraction: ph.fraction * f
				}
			}
		}
	}
	return out
}

// vector is a stream as (n, P, F·h).
fn vector(s flowsheet.Stream) []f64 {
	mut out := s.flows.clone()
	out << s.p
	out << s.total() * s.h
	return out
}

// differenced is a unit's own derivatives by differences of it alone (D5).
fn (mut r Run) differenced(i int, ins []flowsheet.Stream, tins [][]f64, out flowsheet.Outcome) ![][]f64 {
	p := r.l.sheet.units[i]
	fl := r.fluid(i)
	r.alone[p.unit.type_name().all_after_last('.')]++
	nc, m := r.nc, r.m
	base := out.outlets.map(vector(it))
	mut outs := [][]f64{len: out.outlets.len, init: []f64{len: (nc + 2) * m}}
	for k, s in ins {
		if tins[k].all(it == 0.0) {
			continue
		}
		x := vector(s)
		for q in 0 .. nc + 2 {
			size := if q < nc {
				s.total()
			} else if q == nc {
				s.p
			} else {
				s.total() * thermo.r_gas * s.t
			}
			h := 1e-6 * size
			mut y := x.clone()
			y[q] += h
			f := numeric.sum(y[..nc])
			moved := flowsheet.feed_ph(fl, y[..nc], y[nc], y[nc + 1] / f)!
			mut all := ins.clone()
			all[k] = moved
			o := p.unit.calculate(fl, all)!
			for z, w in o.outlets {
				for a, v in vector(w) {
					d := (v - base[z][a]) / h
					for j in 0 .. m {
						outs[z][a * m + j] += d * tins[k][q * m + j]
					}
				}
			}
		}
	}
	return outs
}

fn (mut r Run) pass(units []int) ! {
	t0 := time.sys_mono_now()
	for i in units {
		p := r.l.sheet.units[i]
		o := p.unit.calculate(r.fluid(i), p.inlets.map(r.have[it]))!
		r.outcomes[i] = o
		for k, s in p.outlets {
			r.have[s] = o.outlets[k]
		}
	}
	r.passes++
	r.ns_pass += i64(time.sys_mono_now() - t0)
}

fn (r Run) tears(names []string) []f64 {
	mut x := []f64{}
	for s in names {
		t := r.have[s]
		x << t.flows
		x << t.p
		x << t.h
	}
	return x
}

fn (mut r Run) set(names []string, x []f64) ! {
	w := r.nc + 2
	for k, s in names {
		v := x[k * w..(k + 1) * w]
		flows := v[..r.nc].map(math.max(it, 0.0))
		if numeric.sum(flows) <= 0.0 {
			r.have[s] = flowsheet.Stream{
				...r.have[s]
				flows: flows
			}
			continue
		}
		r.have[s] = flowsheet.feed_ph(r.maker_fluid(s), flows, v[r.nc], v[r.nc + 1])!
	}
}

// jacobian is d(g(x) − x)/dx at the pass just made from the tears `at`.
fn (mut r Run) jacobian(b flowsheet.Block, at map[string]flowsheet.Stream, scale []f64) ![]f64 {
	t0 := time.sys_mono_now()
	nc, w := r.nc, r.nc + 2
	n := b.tears.len * w
	r.m = n
	for s in r.have.keys() {
		r.tans[s] = []f64{len: w * n}
	}
	made := b.tears.map(r.have[it])
	for k, s in b.tears {
		mut t := []f64{len: w * n}
		for q in 0 .. nc + 1 {
			t[q * n + k * w + q] = 1.0
		}
		for q in 0 .. nc {
			t[(nc + 1) * n + k * w + q] = at[s].h
		}
		t[(nc + 1) * n + k * w + nc + 1] = at[s].total()
		r.tans[s] = t
		r.have[s] = at[s]
	}
	for i in b.units {
		tans := r.tangents(i)!
		for k, s in r.l.sheet.units[i].outlets {
			r.tans[s] = tans[k]
			r.have[s] = r.outcomes[i].outlets[k]
		}
	}
	mut a := []f64{len: n * n}
	for k, s in b.tears {
		t, st := r.tans[s], made[k]
		f := st.total()
		for j in 0 .. n {
			mut df := 0.0
			for q in 0 .. nc {
				a[(k * w + q) * n + j] = t[q * n + j]
				df += t[q * n + j]
			}
			a[(k * w + nc) * n + j] = t[nc * n + j]
			a[(k * w + nc + 1) * n + j] = if f > 0.0 {
				(t[(nc + 1) * n + j] - st.h * df) / f
			} else {
				0.0
			}
		}
	}
	for i in 0 .. n {
		a[i * n + i] -= 1.0
		for j in 0 .. n {
			a[i * n + j] *= scale[j] / scale[i]
		}
	}
	r.ns_tan += i64(time.sys_mono_now() - t0)
	return a
}

fn (mut r Run) newton(b flowsheet.Block, flow f64) !(int, string) {
	w := r.nc + 2
	n := b.tears.len * w
	mut x := r.tears(b.tears)
	mut scale := []f64{}
	for s in b.tears {
		t := r.have[s]
		scale << []f64{len: r.nc, init: flow}
		scale << t.p
		scale << 8.314 * t.t
	}
	mut trail := []string{}
	r.set(b.tears, x)!
	mut at := map[string]flowsheet.Stream{}
	for s in b.tears {
		at[s] = r.have[s]
	}
	r.pass(b.units)!
	mut g := r.tears(b.tears)
	for it in 0 .. 40 {
		mut f := []f64{len: n}
		mut worst := 0.0
		for i in 0 .. n {
			f[i] = (g[i] - x[i]) / scale[i]
			worst = math.max(worst, math.abs(f[i]))
		}
		trail << '${worst:.0e}'
		if worst <= 1e-9 {
			return it, trail.join(' ')
		}
		dx := numeric.lu_factor(r.jacobian(b, at, scale)!, n)!.solve(f)!
		mut step := 1.0
		for {
			mut xt := x.clone()
			for i in 0 .. n {
				xt[i] -= step * dx[i] * scale[i]
				if i % w < r.nc && xt[i] < 0.0 {
					xt[i] = 0.0
				}
			}
			if gt := r.trial(b, xt, mut at) {
				mut wt := 0.0
				for i in 0 .. n {
					wt = math.max(wt, math.abs((gt[i] - xt[i]) / scale[i]))
				}
				if wt <= 2.0 * worst {
					x, g = xt.clone(), gt.clone()
					break
				}
			}
			step /= 2.0
			r.halved++
			if step < 1e-3 {
				return error('stuck after ${trail.join(' ')}')
			}
		}
	}
	return error('not converged: ${trail.join(' ')}')
}

fn (mut r Run) trial(b flowsheet.Block, x []f64, mut at map[string]flowsheet.Stream) ![]f64 {
	r.set(b.tears, x)!
	mut now := map[string]flowsheet.Stream{}
	for s in b.tears {
		now[s] = r.have[s]
	}
	r.pass(b.units)!
	for s in b.tears {
		at[s] = now[s]
	}
	return r.tears(b.tears)
}

fn solve(l flowsheet.Loaded) !string {
	nc := l.fluid.model.components().len
	if l.plan.blocks.all(it.tears.len == 0) {
		return error('no recycle')
	}
	t0 := time.sys_mono_now()
	mut sm := ''
	mut sol := flowsheet.Solution{}
	if s := l.solve() {
		sol = s
		sm = '${sol.history.map(it.residuals.len)} passes, ${f64(time.sys_mono_now() - t0) / 1e6:.1f} ms'
	} else {
		sm = 'fails (${err.msg()#[..90]})'
	}
	mut r := Run{
		l:  l
		nc: nc
	}
	mut mix := []f64{len: nc}
	for f in l.sheet.feeds {
		r.have[f.name] = f.stream
		for c in 0 .. nc {
			mix[c] += f.stream.flows[c]
		}
	}
	first := l.sheet.feeds[0].stream
	mut out := []string{}
	t1 := time.sys_mono_now()
	for b in l.plan.blocks {
		for t in b.tears {
			r.have[t] = l.params.estimates[t] or {
				flowsheet.feed_tp(r.maker_fluid(t), mix.map(it * 1e-3), first.t, first.p)!
			}
		}
		r.pass(b.units)!
		if b.tears.len > 0 {
			its, trail := r.newton(b, numeric.sum(mix)) or {
				return 'today ${sm}; Newton ${err.msg()}'
			}
			out << '${its} iterations [${trail}]'
		}
	}
	ms := f64(time.sys_mono_now() - t1) / 1e6
	mut off := 0.0
	for s, a in r.have {
		z := sol.streams[s] or { continue }
		for c in 0 .. nc {
			off = math.max(off, math.abs(a.flows[c] - z.flows[c]) / numeric.sum(mix))
		}
	}
	alone := if r.alone.len > 0 { ', alone ${r.alone}' } else { '' }
	return 'today ${sm}; Newton ${out.join('; ')}, ${r.passes} passes, ${r.halved} halved, ${ms:.1f} ms (passes ${f64(r.ns_pass) / 1e6:.1f}, derivatives ${f64(r.ns_tan) / 1e6:.1f}${alone}), flows off by ${off:.0e}'
}

fn load(path string) !flowsheet.Loaded {
	mut makers := reactors.makers()
	for k, m in columns.makers() {
		makers[k] = m
	}
	return flowsheet.load(path, makers: makers)!
}

fn main() {
	args := os.args[1..]
	if args.len == 6 && args[0] == '--sweep' {
		l := load(args[1])!
		input := l.input(args[2])!
		from, to, points := args[3].f64(), args[4].f64(), args[5].int()
		for k in 0 .. points {
			v := from + (to - from) * f64(k) / math.max(points - 1, 1)
			line := solve(l.with([input], [v])!) or { err.msg() }
			println('${v:.4f}: ${line}')
			flush_stdout()
		}
		return
	}
	for path in args {
		line := solve(load(path)!) or { err.msg() }
		println('${os.file_name(path)}: ${line}')
		flush_stdout()
	}
}
