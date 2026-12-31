module dynamics

import flash
import flowsheet
import math
import quantity
import reactors
import thermo

// The flowsheet at an instant (D17, D19): from what each vessel holds and where each
// controller has got to, everything that flows, and so how fast each is changing.

// settle is how fast a vessel held at its pressure comes back to it, s.
const settle = 10.0

// Piece is one change of a thing: from one value to another, at once or over a while.
struct Piece {
	at    f64
	until f64
	from  f64
	to    f64
}

// Scheduled is a thing the run's changes change: an input, or a controller's set point.
struct Scheduled {
	key        string
	input      ?flowsheet.Input
	controller int = -1
	pieces     []Piece
}

// at is its value at t, and how fast it moves, in the stretch of the run that began at
// from: at the moment of a change, what comes after it.
fn (s Scheduled) at(t f64, from f64) (f64, f64) {
	mut v := s.pieces[0].from
	for p in s.pieces {
		if from < p.at {
			break
		}
		if from < p.until {
			rate := (p.to - p.from) / (p.until - p.at)
			return p.from + rate * (t - p.at), rate
		}
		v = p.to
	}
	return v, 0.0
}

// Loop is a controller in a run, with the places of its states, -1 for one it has none
// of.
struct Loop {
	plan   flowsheet.ControllerPlan
	own    bool // it reads what a vessel holds, at once
	late   int = -1 // else what it has heard so far
	sum    int = -1 // its integral
	smooth int = -1 // its measurement, smoothed for its derivative
}

// Motion is a flowsheet moving: rodas4's problem.
struct Motion {
	l         flowsheet.Loaded // the file, its specs met
	vessels   []Vessel
	net       Network
	loops     []Loop
	scheduled []Scheduled
	states    int
	sums      int // where what has gone in and out begins, after everything else
	nc        int
	base      []f64 // a molar enthalpy for each component, for those sums
	feels     bool  // some valve's flow changes what reaches it
mut:
	makings []reactors.Making
	passing flowsheet.Passing
	from    f64  // when this stretch of the run began
	resting bool // each controller holds what it moves where the file has it
	near    []flash.FlashResult
	target  []f64 // each vessel's P at the start
	guess   []f64 // each path's flow, mol/s
	slopes  []f64 // each path's of by_values, as last found
	sizes   []f64 // each path's valve wide open, or 0 till it's known
	outlet  []f64 // each path's valve's own outlet pressure, or 0 for its file's
	pv      []f64
	// size is each state's own scale: the integrator's are this many times smaller, so
	// that moles, joules and openings are all near 1.
	size  []f64
	count int // how many instants were asked for
	// The points the integrator has accepted.
	ts    []f64
	ys    [][]f64
	fs    [][]f64
	nears [][]flash.FlashResult
	by    Watcher
}

// Watcher hears how far a run has got, and may stop it.
pub interface Watcher {
mut:
	at(t f64)
	stop() bool
}

// Unwatched is no watcher.
pub struct Unwatched {}

// at hears nothing.
pub fn (mut u Unwatched) at(_ f64) {}

// stop is never.
pub fn (mut u Unwatched) stop() bool {
	return false
}

const was_stopped = 'the run was stopped'

// Instant is the flowsheet at one.
struct Instant {
mut:
	now   []Now
	dy    []f64
	jac   []f64
	dfdt  []f64
	flows []f64 // each path's, mol/s
	// Each path's valve: choked, and how open.
	choked  []bool
	opening []f64
	// starved is each path whose vessel is running out of what it draws on, and which
	// would flow more.
	starved []bool
	reading []f64 // each controller's, as it is
	heard   []f64 // and as it has heard it
	point   []f64
	output  []f64
	limited []bool
}

// eval is how fast everything moves.
fn (mut r Motion) eval(t f64, y []f64, mut dy []f64) ! {
	if r.by.stop() {
		return error(was_stopped)
	}
	got := r.instant(t, r.whole(y), false)!
	for k, x in got.dy {
		dy[k] = x / r.size[k]
	}
}

// whole is the integrator's states in their own units.
fn (r Motion) whole(y []f64) []f64 {
	return []f64{len: y.len, init: y[index] * r.size[index]}
}

// jacobian is how that moves with everything. rodas4 asks for it once at each point it
// accepts, so what those points were is kept here.
fn (mut r Motion) jacobian(t f64, y []f64, mut jac []f64, mut dfdt []f64) ! {
	at := r.whole(y)
	got := r.instant(t, at, true)!
	for k, x in got.jac {
		jac[k] = x * r.size[k % y.len] / r.size[k / y.len]
	}
	for k, x in got.dfdt {
		dfdt[k] = x / r.size[k]
	}
	r.near = got.now.map(it.r)
	r.guess = got.flows.clone()
	r.ts << t
	r.ys << at
	r.fs << got.dy.clone()
	r.nears << r.near.clone()
	r.by.at(t)
}

// Pace is a scheduled input as it moves.
struct Pace {
	input flowsheet.Input
	rate  f64
}

// input_row is how a unit's own input moves, or still.
fn input_row(moving []flowsheet.MovingInput, unit int, path string, m int) []f64 {
	for x in moving {
		if x.input.table == 'unit' && x.input.index == unit && x.input.path == path {
			return x.row
		}
	}
	return []f64{len: m}
}

fn pace_of(paces []Pace, unit int, path string) f64 {
	for x in paces {
		if x.input.table == 'unit' && x.input.index == unit && x.input.path == path {
			return x.rate
		}
	}
	return 0.0
}

// kept is what holds vessel k from outside now.
fn (r Motion) kept(k int, l flowsheet.Loaded, moving []flowsheet.MovingInput, paces []Pace, m int) Kept {
	v := r.vessels[k]
	u := l.sheet.units[v.unit].unit
	t, duty, _ := heat_of(u)
	mut p := 0.0
	if u is flowsheet.FlashDrum {
		p = u.outlet_p
	}
	if u is flowsheet.Tank {
		p = u.spec.outlet_p
	}
	return Kept{
		t:     t
		p:     if p > 0.0 { p } else { r.target[k] }
		dt:    input_row(moving, v.unit, 'T', m)
		dp:    input_row(moving, v.unit, 'P', m)
		t_dot: pace_of(paces, v.unit, 'T')
		p_dot: pace_of(paces, v.unit, 'P')
		duty:  duty
		dduty: input_row(moving, v.unit, 'duty', m)
	}
}

// instant is the flowsheet at t. exact is with how everything moves: a column for each
// state, one for time, and one for a path's own flow while it's being found.
fn (mut r Motion) instant(t f64, y []f64, exact bool) !Instant {
	m := if exact {
		r.states + 2
	} else if r.feels {
		1
	} else {
		0
	}
	r.count++
	mut out := Instant{
		dy:      []f64{len: r.states}
		flows:   []f64{len: r.net.paths.len}
		choked:  []bool{len: r.net.paths.len}
		opening: []f64{len: r.net.paths.len}
		starved: []bool{len: r.net.paths.len}
		reading: []f64{len: r.loops.len}
		heard:   []f64{len: r.loops.len}
		point:   r.loops.map(it.plan.set_point)
		output:  []f64{len: r.loops.len}
		limited: []bool{len: r.loops.len}
	}
	mut rows := [][]f64{len: r.states, init: []f64{len: m}}
	mut inputs := []flowsheet.Input{}
	mut values := []f64{}
	mut moving := []flowsheet.MovingInput{}
	mut paces := []Pace{}
	mut dpoint := []f64{len: r.loops.len}
	for s in r.scheduled {
		v, rate := s.at(t, r.from)
		if input := s.input {
			inputs << input
			values << v
			if rate != 0.0 {
				paces << Pace{input, rate}
				if exact {
					moving << flowsheet.MovingInput{input, scaled_row(m, r.states, rate)}
				}
			}
		} else {
			out.point[s.controller] = v
			dpoint[s.controller] = rate
		}
	}
	mut l := if inputs.len > 0 { r.l.with(inputs, values)! } else { r.l }
	for k, v in r.vessels {
		out.now << v.state(y, m, exact, r.kept(k, l, moving, paces, m), r.near[k])!
	}
	r.begin(l, m, moving, out.now)
	if r.loops.len > 0 {
		mut moved := []f64{cap: r.loops.len}
		for c, loop in r.loops {
			mut x := 0.0
			mut dx := []f64{len: m}
			if loop.own {
				x, dx = r.reading(loop, m)!
				out.reading[c] = x
			} else {
				x = y[loop.late]
				if exact {
					dx[loop.late] = 1.0
				}
			}
			out.heard[c] = x
			got := loop.act(y, x, dx, out.point[c], scaled_row(m, r.states, dpoint[c]), exact)
			mut u := got.u
			mut row := got.du.clone()
			if r.resting {
				u = loop.plan.moves.value
				row = []f64{len: m}
			}
			for q, at in got.states {
				out.dy[at] = got.rates[q]
				rows[at] = got.drates[q].clone()
			}
			out.output[c] = u
			out.limited[c] = got.limited
			moved << u
			if exact {
				moving << flowsheet.MovingInput{loop.plan.moves, row}
			}
		}
		l = l.with(r.loops.map(it.plan.moves), moved)!
		r.begin(l, m, moving, out.now)
	}
	kept := []Kept{len: r.vessels.len, init: r.kept(index, l, moving, paces, m)}
	for task in r.net.tasks {
		if task.path >= 0 {
			r.along(task.path, mut out, kept, moving, l, m, exact)!
		}
		if task.unit >= 0 {
			r.passing.run(task.unit)!
		}
		if task.vessel >= 0 {
			r.fills(task.vessel, mut out, mut rows, kept[task.vessel], m, exact)!
		}
	}
	for c, loop in r.loops {
		if loop.own {
			continue
		}
		x, dx := r.reading(loop, m)!
		out.reading[c] = x
		out.dy[loop.late] = (x - y[loop.late]) / loop.plan.lag
		for j in 0 .. m {
			rows[loop.late][j] = dx[j] / loop.plan.lag
		}
		if exact {
			rows[loop.late][loop.late] -= 1.0 / loop.plan.lag
		}
	}
	r.passes(mut out, mut rows, kept, m)
	if exact {
		out.jac = []f64{cap: r.states * r.states}
		out.dfdt = []f64{cap: r.states}
		for row in rows {
			out.jac << row[..r.states]
			out.dfdt << row[r.states]
		}
	}
	return out
}

// begin puts what the vessels hold where everything else can read it.
fn (mut r Motion) begin(l flowsheet.Loaded, m int, moving []flowsheet.MovingInput, now []Now) {
	r.passing.begin(l, m, moving)
	for k, v in r.vessels {
		x := now[k]
		mut amount := []f64{len: m}
		for q, d in x.dn {
			amount[q % m] += d
		}
		r.passing.holds(v.unit, flowsheet.VesselState{x.r.t, x.r.p, x.level, x.total}, flowsheet.VesselMoves{
			t:      x.dt
			p:      x.dp
			level:  x.dlevel
			amount: amount
		})
	}
}

// reading is what a controller reads now, and how it moves.
fn (mut r Motion) reading(loop Loop, m int) !(f64, []f64) {
	x := r.passing.values([loop.plan.reads])[0]
	if x.why != '' || !math.is_finite(x.value) {
		return error('controller ${loop.plan.name} has nothing to read: ${x.why}')
	}
	if m == 0 {
		return x.value, []f64{}
	}
	return x.value, r.passing.rows([loop.plan.reads])![0]
}

fn scaled_row(m int, at int, value f64) []f64 {
	mut out := []f64{len: m}
	if at < m {
		out[at] = value
	}
	return out
}

// along finds a path's flow and takes it through what's on the way to its valve.
fn (mut r Motion) along(k int, mut out Instant, kept []Kept, moving []flowsheet.MovingInput, l flowsheet.Loaded, m int, exact bool) ! {
	p := r.net.paths[k]
	mut src := Source{}
	mut unit := -1
	if p.feed >= 0 {
		r.passing.feed(p.feed)!
		s, g := r.passing.stream(p.name)
		if p.setter == .feed {
			out.flows[k] = s.total()
			return
		}
		src = entering(s, g, r.passing.fluid(p.name), m)
	} else {
		unit = r.vessels[p.vessel].unit
		port := l.sheet.units[unit].unit.outlet_ports()[p.port]
		src = r.vessels[p.vessel].leaving(out.now[p.vessel], port, m)
	}
	mut w := 0.0
	mut dw := []f64{len: m}
	mut wants := false // it would flow, were there anything there
	mut through := false // what's on the way to its valve is as it is with this flow
	match p.setter {
		.feed {}
		.drawn {
			w, dw, wants = drawn(l, unit, p.port, src, moving, m)
		}
		.holds {
			w, dw = r.letting(p, out.now[p.vessel], kept[p.vessel], src, m, exact)!
		}
		.valve {
			at := r.setting(k, src, out, moving, l, m)!
			out.opening[k] = opened_by(l, p.valve)
			wants = out.opening[k] > 0.0
			if p.before.len == 0 {
				e := if p.feed >= 0 {
					r.arriving(p, src, 1.0, []f64{len: m}, m)!
				} else {
					src.entry
				}
				w, dw = r.passed(k, e, src, at, mut out, m)!
			} else {
				if p.before.any(l.sheet.units[it].unit !is flowsheet.Differentiable) {
					flow, moves := r.by_values(k, p, src, at, mut out, m, exact)!
					if f := flow {
						w, dw = f, moves.clone()
						through = true
					}
				}
				if !through {
					w, dw = r.found(k, p, src, at, mut out, m)!
				}
			}
		}
	}
	if !(w >= 0.0) || !math.is_finite(w) {
		return error('${p.name} would flow at ${quantity.said(w, .molar_flow)}')
	}
	out.flows[k] = w
	out.starved[k] = src.share < 1.0 && wants
	if !through {
		s, g := src.flowing(w, dw)
		r.passing.put(p.name, s, g)
	}
	if p.setter != .valve {
		return
	}
	for i in p.before {
		if !through {
			r.passing.run(i)!
		}
	}
	at := r.setting(k, src, out, moving, l, m)!
	r.passing.run_valve(p.valve, at.p2, at.dp2, at.head)!
}

fn opened_by(l flowsheet.Loaded, valve int) f64 {
	s := opened(l.sheet.units[valve].unit) or { return 0.0 }
	return s.opening
}

// drawn is a flow a vessel's outlet is given.
fn drawn(l flowsheet.Loaded, unit int, place int, src Source, moving []flowsheet.MovingInput, m int) (f64, []f64, bool) {
	u := l.sheet.units[unit].unit
	port := u.outlet_ports()[place]
	mut flow, mut per := 0.0, 1.0
	mut by_mass := false
	if u is flowsheet.Holds {
		h := u.holdup() or { flowsheet.Holdup{} }
		for d in h.drawn {
			if d.port == port {
				flow, by_mass = d.flow, d.by_mass
			}
		}
	}
	if by_mass {
		per = src.mw
	}
	w := flow / per * src.share
	if m == 0 {
		return w, []f64{}, flow > 0.0
	}
	mut dw := input_row(moving, unit, if port == 'out' { 'outlet_flow' } else { '${port}_flow' },
		m).map(it / per * src.share)
	for j in 0 .. m {
		dw[j] += flow / per * src.dshare[j]
		if by_mass {
			dw[j] -= w * src.dmw[j] / per
		}
	}
	return w, dw, flow > 0.0
}

// setting is how a path's valve stands now.
fn (mut r Motion) setting(k int, src Source, out Instant, moving []flowsheet.MovingInput, l flowsheet.Loaded, m int) !Setting {
	p := r.net.paths[k]
	u := l.sheet.units[p.valve].unit
	s := opened(u) or { return error('${u.name} has no opening') }
	share, slope := s.opening_share(s.opening)
	size := if s.kv > 0.0 { s.kv / 10.0 } else { r.sizes[k] }
	mut p2, mut dp2 := 0.0, []f64{len: m}
	if p.into >= 0 {
		p2 = out.now[p.into].r.p + p.over
		if m > 0 {
			dp2 = out.now[p.into].dp.clone()
		}
	} else if u is flowsheet.Valve {
		if u.mode == .outlet_p {
			p2 = u.value
			dp2 = input_row(moving, p.valve, 'outlet_P', m)
		} else {
			p2 = r.outlet[k]
		}
	}
	return Setting{
		k:     size * share
		dk:    input_row(moving, p.valve, 'opening', m).map(it * size * slope)
		head:  src.head
		dhead: if src.dhead.len == m { src.dhead } else { []f64{len: m} }
		p2:    p2
		dp2:   dp2
		xt:    s.xt
		fl:    s.fl
	}
}

// arriving is what reaches a path's valve when w of its source flows.
fn (mut r Motion) arriving(p Path, src Source, w f64, dw []f64, m int) !Entry {
	s, g := src.flowing(w, dw)
	r.passing.put(p.name, s, g)
	mut name := p.name
	for i in p.before {
		r.passing.run(i)!
		name = r.l.sheet.units[i].outlets[0]
	}
	last, _ := r.passing.stream(name)
	moves := if m > 0 { r.passing.state(name)! } else { flash.Tangents{} }
	return entry(last, moves, r.passing.fluid(name), m)
}

// passed is a valve's flow, in moles of its path's source. The first time, a valve with
// no Kv is given the size that passes the flow it had.
fn (mut r Motion) passed(k int, e Entry, src Source, at Setting, mut out Instant, m int) !(f64, []f64) {
	p := r.net.paths[k]
	fl := r.passing.fluid(r.l.sheet.units[p.valve].inlets[0])
	mut use := at
	if r.sizes[k] < 0.0 {
		one := e.through(Setting{
			...at
			k:     1.0
			dk:    []f64{}
			dhead: []f64{}
			dp2:   []f64{}
		}, fl, r.pv[k], 0)!
		s := opened(r.l.sheet.units[p.valve].unit) or { flowsheet.Sizing{} }
		share, _ := s.opening_share(s.opening)
		if !(one.w * share > 0.0) {
			return refuse(r.l.sheet.units[p.valve].unit.name, 'it would pass nothing at the start, ${s.opening * 100:.3g}% open from ${quantity.said(e.p + at.head, .pressure)} to ${quantity.said(at.p2, .pressure)}, so no size gives it the steady flow: give it its Kv')
		}
		r.sizes[k] = r.guess[k] * src.mw / (one.w * share)
		use = Setting{
			...at
			k: r.sizes[k] * share
		}
	}
	got := e.through(use, fl, r.pv[k], m)!
	if got.pv > 0.0 {
		r.pv[k] = got.pv
	}
	out.choked[k] = got.choked
	w := got.w / src.mw * src.share
	if m == 0 {
		return w, []f64{}
	}
	return w, []f64{len: m, init: got.dw[index] / src.mw * src.share +
		got.w / src.mw * src.dshare[index] - w * src.dmw[index] / src.mw}
}

// by_values is a path's flow where a unit before its valve can only be differenced, a
// pipe say (M16's D18), whose slope takes four more of it for each thing that moves: by
// secants, on what's let through alone, the first slope the last one found; then, where
// it's wanted, how it moves, once. What's on the way is left as it is with that flow. It's
// none where the secants lead nowhere, for found to look.
fn (mut r Motion) by_values(k int, p Path, src Source, at Setting, mut out Instant, m int, exact bool) !(?f64, []f64) {
	mut w := math.max(r.guess[k], 1e-12)
	mut slope := r.slopes[k]
	mut was, mut gap := 0.0, 0.0
	mut there := false
	for tried in 0 .. 12 {
		s, _ := src.flowing(w, []f64{len: m})
		r.passing.put(p.name, s, flowsheet.still(r.nc, m))
		mut name := p.name
		for i in p.before {
			r.passing.run(i)!
			name = r.l.sheet.units[i].outlets[0]
		}
		last, _ := r.passing.stream(name)
		got, _ := r.passed(k, entry(last, flash.Tangents{}, r.passing.fluid(name), 0), src, at, mut out, 0)!
		if tried > 0 && math.abs(w - was) > 1e-9 * w {
			slope = ((w - got) - gap) / (w - was)
			if !(slope > 0.0) {
				break
			}
			r.slopes[k] = slope
		}
		step := (got - w) / slope
		if math.abs(step) <= by_values_tol * w {
			there = true
			break
		}
		was, gap = w, w - got
		w = if w + step > 0.0 { w + step } else { 0.1 * w }
	}
	if !there {
		return none, []f64{}
	}
	if !exact {
		return w, []f64{len: m}
	}
	e := r.arriving(p, src, w, unit_row(m, m - 1), m)!
	_, by := r.passed(k, e, src, at, mut out, m)!
	steep := 1.0 - by[m - 1]
	if !(steep > 0.0) {
		return none, []f64{}
	}
	mut dw := by.map(it / steep)
	dw[m - 1] = 0.0
	mut names := [p.name]
	names << p.before.map(r.l.sheet.units[it].outlets[0])
	r.passing.turn(names, p.before, dw)
	return w, dw
}

// by_values_tol is how closely by_values finds a flow, over it: a thousandth of what the
// integrator is asked for, at its tightest.
const by_values_tol = 1e-10

// found is a path's flow where units before its valve change with it: Newton on it.
fn (mut r Motion) found(k int, p Path, src Source, at Setting, mut out Instant, m int) !(f64, []f64) {
	mut w := math.max(r.guess[k], 1e-12)
	for _ in 0 .. 50 {
		e := r.arriving(p, src, w, unit_row(m, m - 1), m)!
		got, by := r.passed(k, e, src, at, mut out, m)!
		slope := 1.0 - by[m - 1]
		if !(slope > 0.0) {
			return error('${p.name} has no steady flow through ${r.l.sheet.units[p.valve].unit.name}: more flow opens the way for more')
		}
		step := (got - w) / slope
		if math.abs(step) <= 1e-12 * math.max(w, math.abs(got)) || (got == 0.0 && w <= 1e-9) {
			mut dw := by.map(it / slope)
			dw[m - 1] = 0.0
			return math.max(w + step, 0.0), dw
		}
		w = math.max(w + step, 0.1 * w)
	}
	return error("${p.name}'s flow through ${r.l.sheet.units[p.valve].unit.name} couldn't be found")
}

// Net is what goes into a vessel less what comes out, and what's made in it.
struct Net {
mut:
	n  []f64 // mol/s
	dn []f64 // nc rows of m
	h  f64   // W, with the streams
	dh []f64
}

// into is a vessel's. An outlet whose flow isn't found yet takes nothing.
fn (mut r Motion) into(k int, now Now, m int, exact bool) !Net {
	v := r.vessels[k]
	mut out := Net{
		n:  []f64{len: r.nc}
		dn: []f64{len: r.nc * m}
		dh: []f64{len: m}
	}
	inlets, tangents := r.passing.entering(v.unit)!
	for q, s in inlets {
		for i, x in s.flows {
			out.n[i] += x
		}
		out.h += s.total() * s.h
		if m > 0 {
			for j, x in tangents[q].n {
				out.dn[j] += x
			}
			for j, x in tangents[q].h {
				out.dh[j] += x
			}
		}
	}
	for name in r.l.sheet.units[v.unit].outlets {
		s, g := r.passing.stream(name)
		for i, x in s.flows {
			out.n[i] -= x
		}
		out.h -= s.total() * s.h
		if m > 0 {
			for j, x in g.n {
				out.dn[j] -= x
			}
			for j, x in g.h {
				out.dh[j] -= x
			}
		}
	}
	if v.making >= 0 {
		made := r.makings[v.making].at(now.r.t, now.r.p, now.n, exact) or {
			return error('${v.name}: ${err.msg()}')
		}
		for i, x in made.n {
			out.n[i] += x
			if exact {
				for j in 0 .. m {
					out.dn[i * m + j] += made.t[i] * now.dt[j] + made.p[i] * now.dp[j]
				}
				for q in 0 .. r.nc {
					by := made.by[i * r.nc + q]
					if by != 0.0 {
						for j in 0 .. m {
							out.dn[i * m + j] += by * now.dn[q * m + j]
						}
					}
				}
			}
		}
	}
	return out
}

// Going is how fast a vessel's own amounts, and the two things held, are moving.
struct Going {
	z  []f64
	dz [][]f64
}

fn (v Vessel) going(net Net, now Now, kept Kept, m int) Going {
	nc := net.n.len
	mut z := net.n.clone()
	mut dz := [][]f64{}
	by_p := v.basis[1] == .p
	z << if v.warm {
		net.h + kept.duty + if by_p { now.vol * kept.p_dot } else { 0.0 }
	} else {
		kept.t_dot
	}
	z << if by_p { kept.p_dot } else { 0.0 }
	if m > 0 {
		for i in 0 .. nc {
			dz << net.dn[i * m..(i + 1) * m].clone()
		}
		mut first := []f64{len: m}
		if v.warm {
			for j in 0 .. m {
				first[j] = net.dh[j] + kept.dduty[j]
				if by_p {
					first[j] += now.dvol[j] * kept.p_dot
				}
			}
		}
		dz << first
		dz << []f64{len: m}
	}
	return Going{z, dz}
}

// bent is how a vessel's slopes move with everything.
fn (v Vessel) bent(now Now, rows [][]f64, m int) [][]f64 {
	return rows.map(now.through(it, m))
}

// letting is the flow that keeps a vessel at its pressure, or its volume: what leaves it
// so that what's kept comes back to what it should be. It can only let out.
fn (mut r Motion) letting(p Path, now Now, kept Kept, src Source, m int, exact bool) !(f64, []f64) {
	v := r.vessels[p.vessel]
	net := r.into(p.vessel, now, m, exact)!
	to := v.going(net, now, kept, m)
	slopes, _ := v.slopes(now.local)
	target, rate := if v.constant == .volume {
		v.holds.volume, 0.0
	} else {
		kept.p, kept.p_dot
	}
	mut out := src.x.clone()
	out << if v.warm { src.stream.h } else { 0.0 }
	out << 0.0
	up := dot(slopes, to.z) - rate + (now.kept - target) / settle
	down := dot(slopes, out)
	if !(down > 0.0) {
		return error("${v.name} can't be held at its ${if v.constant == .volume {
			'volume'
		} else {
			'pressure'
		}}: letting ${p.name} out wouldn't lower it")
	}
	if up <= 0.0 {
		return 0.0, []f64{len: m}
	}
	w := up / down
	if m == 0 {
		return w * src.share, []f64{}
	}
	mut dw := []f64{len: m}
	if exact {
		by_kept, _ := v.bends(now)!
		bent := v.bent(now, by_kept, m)
		dkept := if v.constant == .volume { now.dvol } else { now.dp }
		for j in 0 .. m {
			mut dup := (dkept[j] - if v.constant == .pressure { kept.dp[j] } else { 0.0 }) / settle
			mut ddown := if v.warm { slopes[r.nc] * src.dh[j] } else { 0.0 }
			for a, s in slopes {
				dup += bent[a][j] * to.z[a] + s * to.dz[a][j]
				ddown += bent[a][j] * out[a]
				if a < r.nc {
					ddown += s * src.dx[a * m + j]
				}
			}
			dw[j] = (dup - w * ddown) / down * src.share + w * src.dshare[j]
		}
	}
	return w * src.share, dw
}

// fills is how fast what a vessel holds changes, and the heat it takes.
fn (mut r Motion) fills(k int, mut out Instant, mut rows [][]f64, kept Kept, m int, exact bool) ! {
	v, now := r.vessels[k], out.now[k]
	net := r.into(k, now, m, exact)!
	to := v.going(net, now, kept, m)
	for i in 0 .. r.nc {
		out.dy[v.at + i] = net.n[i]
		if m > 0 {
			rows[v.at + i] = to.dz[i].clone()
		}
	}
	mut duty := kept.duty
	mut dduty := kept.dduty.clone()
	if v.warm {
		at := v.at + r.nc
		out.dy[at] = to.z[r.nc] - dot(v.base, net.n)
		if m > 0 {
			mut row := to.dz[r.nc].clone()
			for q, x in net.dn {
				row[q % m] -= x * v.base[q / m]
			}
			rows[at] = row
		}
	} else {
		_, slopes := v.slopes(now.local)
		by_p := v.basis[1] == .p
		work := if by_p { now.vol * kept.p_dot } else { 0.0 }
		duty = dot(slopes, to.z) - net.h - work
		dduty = []f64{len: m}
		if exact {
			_, by_energy := v.bends(now)!
			bent := v.bent(now, by_energy, m)
			for j in 0 .. m {
				for a, s in slopes {
					dduty[j] += bent[a][j] * to.z[a] + s * to.dz[a][j]
				}
				dduty[j] -= net.dh[j] + if by_p { now.dvol[j] * kept.p_dot } else { 0.0 }
			}
		}
	}
	r.passing.takes(v.unit, [flowsheet.EnergyStream{'duty', duty}], [dduty])
}

// passes is what goes into the flowsheet and comes out of it, kept so that a run can
// show its balances (criterion 10): each component in, then out, then each one's
// enthalpy over the base, then the heat and work.
fn (r Motion) passes(mut out Instant, mut rows [][]f64, kept []Kept, m int) {
	for side, names in [r.l.sheet.feeds.map(it.name), r.l.sheet.products()] {
		at := r.sums + side * r.nc
		heat := r.sums + 2 * r.nc + side
		for name in names {
			s, g := r.passing.stream(name)
			for i, x in s.flows {
				out.dy[at + i] += x
				out.dy[heat] -= x * r.base[i]
			}
			out.dy[heat] += s.total() * s.h
			for q, x in g.n {
				rows[at + q / m][q % m] += x
				rows[heat][q % m] -= x * r.base[q / m]
			}
			for j, x in g.h {
				rows[heat][j] += x
			}
		}
	}
	at := r.sums + 2 * r.nc + 2
	q, dq := r.passing.added()
	out.dy[at] = q
	for j, x in dq {
		rows[at][j] = x
	}
	for k, v in r.vessels {
		// The air's work on a tank as its pressure is changed.
		if v.basis[1] == .p {
			out.dy[at] += out.now[k].vol * kept[k].p_dot
			for j in 0 .. m {
				rows[at][j] += out.now[k].dvol[j] * kept[k].p_dot
			}
		}
	}
}

// held is all that the vessels hold: each component, and their energy over the base.
fn (r Motion) held(now []Now) ([]f64, f64) {
	mut n := []f64{len: r.nc}
	mut e := 0.0
	for x in now {
		for i, v in x.n {
			n[i] += v
			e -= v * r.base[i]
		}
		e += x.energy
	}
	return n, e
}

// heat_scale is R·T of the hottest vessel, J/mol.
fn heat_scale(now []Now) f64 {
	mut t := 0.0
	for x in now {
		t = math.max(t, x.r.t)
	}
	return thermo.r_gas * t
}
