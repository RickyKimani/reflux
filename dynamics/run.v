module dynamics

import flash
import flowsheet
import math
import numeric
import quantity

// StreamRun is a stream through a run, a value at each time.
pub struct StreamRun {
pub:
	name string
pub mut:
	t     []f64   // K
	p     []f64   // Pa
	flow  []f64   // mol/s
	beta  []f64   // the vapour's share
	flows [][]f64 // each component's, a row for each time
}

// VesselRun is a vessel through a run.
pub struct VesselRun {
pub:
	name string
	unit int
pub mut:
	t      []f64
	p      []f64
	level  []f64
	amount []f64   // mol
	duty   []f64   // W
	n      [][]f64 // each component's, a row for each time
	vapour []f64   // m³
	phases []int
}

// ValveRun is a valve that sets a flow, through a run.
pub struct ValveRun {
pub:
	name string
	kv   f64 // m³/s: the file's, or what passes the steady flow
	// sized is a Kv worked out from the steady answer.
	sized bool
pub mut:
	opening []f64
	flow    []f64 // mol/s
	choked  []bool
}

// ControllerRun is a controller through a run.
pub struct ControllerRun {
pub:
	plan flowsheet.ControllerPlan
pub mut:
	reading   []f64
	set_point []f64
	output    []f64
	limited   []bool
}

// EnergyRun is one of a unit's energy streams, through a run.
pub struct EnergyRun {
pub:
	unit string
	name string
pub mut:
	rate []f64 // W
}

// RecordRun is one of the run's recorded expressions: NaN where it has no value, with
// why the last time.
pub struct RecordRun {
pub:
	name string
	unit string
pub mut:
	value []f64
	why   string
}

// Closure is what went in, what came out and what's held, and how far they are from
// closing (criterion 10).
pub struct Closure {
pub:
	before []f64 // mol of each component held at the start
	after  []f64 // and at the end
	came   []f64 // mol
	went   []f64
	heat   f64 // J, taken by the units
	// How far the worst component, or element, is from closing, over all that was held
	// or passed; and the energy, over that times R·T.
	component f64
	energy    f64
}

// Stopped is a run that couldn't go on.
pub struct Stopped {
pub:
	t   f64 // s
	why string
}

// Result is a run.
pub struct Result {
pub:
	name    string
	plan    flowsheet.DynamicPlan
	start   ?flowsheet.Solution // the steady answer it started from
	settled []string            // the units taken as settled at once (D19)
pub mut:
	times       []f64 // s, one at which something's changed at once twice: just before, and just after
	streams     []StreamRun
	vessels     []VesselRun
	valves      []ValveRun
	controllers []ControllerRun
	energies    []EnergyRun
	records     []RecordRun
	warnings    []string
	closure     Closure
	steps       int
	rejected    int
	evaluations int
	stopped     ?Stopped
	cancelled   bool // it stopped because its watcher said so
}

// run takes a file's [dynamic.NAME] through time.
pub fn run(l flowsheet.Loaded, plan flowsheet.DynamicPlan) !Result {
	return run_watched(l, plan, mut Unwatched{})!
}

// run_watched is run, telling w how far it's got, and stopping when w says so.
pub fn run_watched(file flowsheet.Loaded, plan flowsheet.DynamicPlan, mut w Watcher) !Result {
	no_closed_loop(file)!
	mut l := file
	mut start := ?flowsheet.Solution(none)
	if plan.steady {
		mut stops := flowsheet.stopping(mut w)
		sol := l.solve_watched(mut stops)!
		if sol.specs.len > 0 {
			// The specs are met at the start, and what they varied stays there.
			l = l.with(l.specs.map(it.input), sol.specs.map(it.value))!
		}
		start = sol
	}
	mut m, y0 := motion(l, plan, start, mut w)!
	return m.through(plan, y0, start)!
}

// motion is a file ready to move, and where it starts.
fn motion(l flowsheet.Loaded, plan flowsheet.DynamicPlan, start ?flowsheet.Solution, mut w Watcher) !(Motion, []f64) {
	mut vessels, makings := vessels_of(l)!
	net := network(l, vessels)!
	mut contents := []Contents{}
	for k, v in vessels {
		c := if sol := start { v.from_steady(sol, l)! } else { v.from_own(l)! }
		t, _, cold := heat_of(l.sheet.units[v.unit].unit)
		if cold && t > 0.0 && math.abs(t - c.state.t) > 1e-9 * t {
			return refuse(v.name, "it's held at ${quantity.said(t, .temperature)}, so it can't start at ${quantity.said(c.state.t, .temperature)}")
		}
		contents << c
		vessels[k] = v.based(c.state.t)
	}
	loops, after := loops_of(l, vessels)
	nc := l.names.len
	mut r := Motion{
		l:         l
		vessels:   vessels
		net:       net
		loops:     loops
		scheduled: schedule(l, plan)
		states:    after + 2 * nc + 3
		sums:      after
		nc:        nc
		base:      vessels[0].base
		feels:     net.paths.any(it.before.len > 0)
		makings:   makings
		passing:   l.passing()
		near:      contents.map(it.state)
		target:    contents.map(it.state.p)
		guess:     []f64{len: net.paths.len}
		slopes:    []f64{len: net.paths.len, init: 1.0}
		sizes:     []f64{len: net.paths.len}
		outlet:    []f64{len: net.paths.len}
		pv:        []f64{len: net.paths.len}
		by:        w
	}
	r.no_jumps()!
	for k, p in net.paths {
		if sol := start {
			r.guess[k] = sol.streams[p.name].total()
		}
		if p.valve < 0 {
			continue
		}
		u := l.sheet.units[p.valve].unit
		s := opened(u) or { continue }
		if s.kv == 0.0 {
			if start == none {
				return refuse(u.name, "a run from each vessel's own start has no steady flow to size it by: give it its Kv")
			}
			r.sizes[k] = -1.0
		}
		if u is flowsheet.Valve {
			if p.into < 0 && u.mode != .outlet_p {
				if sol := start {
					r.outlet[k] = sol.streams[l.sheet.units[p.valve].outlets[0]].p
				} else {
					return refuse(u.name, 'what it lets into has no pressure of its own in a run: give it its outlet_P, not a pressure drop')
				}
			}
		}
	}
	mut y := []f64{len: r.states}
	for k, v in vessels {
		c := contents[k]
		for i, x in c.n {
			y[v.at + i] = x
		}
		if v.warm {
			y[v.at + nc] = c.energy - dot(v.base, c.n)
		}
	}
	// Each controller starts from what the file has it moving, having heard what there
	// is to hear then.
	r.resting = true
	r.from = -1.0 // before any change, one at 0 among them
	for loop in loops {
		if loop.late >= 0 {
			y[loop.late] = loop.plan.set_point
		}
	}
	first := r.instant(0.0, y, false)!
	r.resting = false
	r.from = 0.0
	r.guess = first.flows.clone()
	for c, loop in loops {
		x := first.reading[c]
		if loop.late >= 0 {
			y[loop.late] = x
		}
		if loop.smooth >= 0 {
			y[loop.smooth] = (x - loop.plan.low) / (loop.plan.high - loop.plan.low)
		}
		if loop.sum >= 0 {
			y[loop.sum] = -(first.point[c] - x) / (loop.plan.high - loop.plan.low)
		}
	}
	return r, y
}

// loops_of are the file's controllers, their states after the vessels'.
fn loops_of(l flowsheet.Loaded, vessels []Vessel) ([]Loop, int) {
	mut at := 0
	for v in vessels {
		at += v.states()
	}
	mut out := []Loop{}
	for c in l.controllers {
		own := l.held_alone(c.reads)
		mut late, mut sum, mut smooth := -1, -1, -1
		if !own {
			late = at
			at++
		}
		if c.integral > 0.0 {
			sum = at
			at++
		}
		if c.derivative > 0.0 {
			smooth = at
			at++
		}
		out << Loop{c, own, late, sum, smooth}
	}
	return out, at
}

// schedule is what the run's changes change, each through all of them in order.
fn schedule(l flowsheet.Loaded, plan flowsheet.DynamicPlan) []Scheduled {
	mut out := []Scheduled{}
	mut changes := plan.changes.clone()
	changes.sort(a.at < b.at)
	for c in changes {
		if out.any(it.key == c.key) {
			continue
		}
		mut was := if input := c.input {
			input.value
		} else {
			l.controllers[c.controller].set_point
		}
		mut pieces := []Piece{}
		for x in changes {
			if x.key == c.key {
				pieces << Piece{x.at, x.until, was, x.to}
				was = x.to
			}
		}
		out << Scheduled{c.key, c.input, c.controller, pieces}
	}
	return out
}

// no_jumps refuses a change at once of what a vessel is held at, which it can't follow
// at once, and a controller moving it.
fn (r Motion) no_jumps() ! {
	for v in r.vessels {
		paths := [if v.warm { '' } else { 'T' }, if v.basis[1] == .p { 'P' } else { '' }]
		for s in r.scheduled {
			input := s.input or { continue }
			if input.table == 'unit' && input.index == v.unit && input.path in paths
				&& s.pieces.any(it.until == it.at) {
				return refuse(v.name, 'it\'s held at its ${input.path}, which can\'t jump: give the change of ${s.key} some time, as over = "1 min"')
			}
		}
		for loop in r.loops {
			input := loop.plan.moves
			if input.table == 'unit' && input.index == v.unit && input.path in paths {
				return refuse(v.name, "it's held at its ${input.path}, so controller ${loop.plan.name} can't move it: have it move what makes it so, its duty or a flow")
			}
		}
	}
}

// breaks are the times a run starts afresh from: its start, its changes' and its end.
fn (r Motion) breaks(lasts f64) []f64 {
	mut out := [0.0, lasts]
	for s in r.scheduled {
		for p in s.pieces {
			for t in [p.at, p.until] {
				if t > 0.0 && t < lasts && t !in out {
					out << t
				}
			}
		}
	}
	out.sort()
	return out
}

// jumps are the times within a run at which something is changed at once.
fn (r Motion) jumps(lasts f64) []f64 {
	mut out := []f64{}
	for s in r.scheduled {
		for p in s.pieces {
			if p.until == p.at && p.at > 0.0 && p.at < lasts && p.at !in out {
				out << p.at
			}
		}
	}
	return out
}

// through integrates from each break to the next, and keeps what's asked for.
fn (mut r Motion) through(plan flowsheet.DynamicPlan, y0 []f64, start ?flowsheet.Solution) !Result {
	mut out := Result{
		name:    plan.name
		plan:    plan
		start:   start
		settled: settled(r.l, r.vessels)!
	}
	mut kept := []f64{}
	for k in 0 .. int(plan.lasts / plan.every * (1.0 + 1e-12)) + 1 {
		kept << math.min(f64(k) * plan.every, plan.lasts)
	}
	if kept.last() < plan.lasts * (1.0 - 1e-12) {
		kept << plan.lasts
	}
	kept[kept.len - 1] = plan.lasts
	// What's changed at once is kept as it was and as it is, whether or not that's one of them.
	jumps := r.jumps(plan.lasts)
	for t in jumps {
		mut there := false
		for mut k in kept {
			// To the last bit: k·every can round beside it.
			if math.abs(k - t) <= 1e-12 * plan.lasts {
				k = t
				there = true
			}
		}
		if !there {
			kept << t
		}
	}
	kept.sort()
	first := r.instant(0.0, y0, false)!
	held0, energy0 := r.held(first.now)
	r.guess = first.flows.clone()
	r.size = r.sizes_of(first.now)
	breaks := r.breaks(plan.lasts)
	mut y := y0.clone()
	mut next := 0
	mut end := first.now.clone()
	mut span := Spans{}
	for k in 0 .. breaks.len - 1 {
		a, b := breaks[k], breaks[k + 1]
		r.from = a
		r.ts, r.ys, r.fs, r.nears = []f64{}, [][]f64{}, [][]f64{}, [][]flash.FlashResult{}
		mut failed := ''
		mut reached := b
		at := []f64{len: y.len, init: y[index] / r.size[index]}
		if got := numeric.rodas4(mut r, a, at, b, rtol: plan.tol, atol: plan.tol) {
			y = r.whole(got.y)
			out.steps += got.steps
			out.rejected += got.rejected
		} else {
			if err is numeric.OdeError {
				out.cancelled = r.by.stop()
				failed = if out.cancelled { was_stopped } else { err.reason }
				reached = err.t
				y = r.whole(err.y)
				out.steps += err.steps
			} else {
				return err
			}
		}
		if r.ts.len == 0 {
			// Not a step from here: say why here.
			if out.cancelled && k == 0 {
				return error(was_stopped)
			}
			r.instant(a, y, true) or { failed = err.msg() }
			out.stopped = Stopped{a, failed}
			break
		}
		if reached > r.ts.last() {
			there := r.instant(reached, y, true)!
			r.near = there.now.map(it.r)
			r.ts << reached
			r.ys << y.clone()
			r.fs << there.dy.clone()
			r.nears << r.near.clone()
			r.by.at(reached)
		}
		// What's kept up to here: the end of a stretch belongs to the next.
		final := k == breaks.len - 2 || failed != ''
		for next < kept.len && (kept[next] < reached || (final && kept[next] <= reached)) {
			r.keep(kept[next], mut out, mut span)!
			next++
		}
		if failed == '' && !final && b in jumps {
			r.keep(b, mut out, mut span)!
		}
		if failed != '' {
			if out.times.len == 0 || out.times.last() < reached {
				r.keep(reached, mut out, mut span)!
			}
			out.stopped = Stopped{reached, reason_of(failed)}
		}
		r.near = r.nears.last().clone()
		end = r.instant(reached, y, false)!.now.clone()
		if failed != '' {
			break
		}
	}
	out.evaluations = r.count
	out.closure = r.closes(held0, energy0, end, y, first.now)
	limit := math.max(1e-9, 100.0 * plan.tol)
	if !(out.closure.component <= limit) || !(out.closure.energy <= limit) {
		return flowsheet.FlowsheetError{
			kind:   .unbalanced
			reason: "run ${plan.name} doesn't close: what went in, less what came out, is ${out.closure.component:.3g} of its material and ${out.closure.energy:.3g} of its energy from what its vessels hold"
		}
	}
	for v in out.valves {
		share := f64(v.choked.filter(it).len) / f64(v.choked.len)
		if share > 0.0 {
			out.warnings << '${v.name} is choked ${if share == 1.0 {
				'all the time'
			} else {
				'${share * 100:.2g}% of the time'
			}}: its outlet pressure makes no difference then'
		}
	}
	out.warnings << span.said()
	return out
}

// reason_of is why an integration stopped, without the integrator's own words.
fn reason_of(why string) string {
	return if why.contains(': ') && why.starts_with('the step fell to') {
		why.all_after(': ')
	} else {
		why
	}
}

// sizes_of is each state's own scale: what the vessel holds at the start, or, all but
// empty, what it would of an ideal gas at its pressure, and that many R·T.
fn (r Motion) sizes_of(now []Now) []f64 {
	mut out := []f64{len: r.states}
	scale := heat_scale(now)
	mut all := 0.0
	for k, v in r.vessels {
		x := now[k]
		size := math.max(x.total, x.r.p * v.holds.volume / heat_scale([x]))
		all += size
		for i in 0 .. v.states() {
			out[v.at + i] = size * if i == r.nc { heat_scale([x]) } else { 1.0 }
		}
	}
	for loop in r.loops {
		if loop.late >= 0 {
			out[loop.late] = loop.plan.high - loop.plan.low
		}
		if loop.sum >= 0 {
			out[loop.sum] = 1.0
		}
		if loop.smooth >= 0 {
			out[loop.smooth] = 1.0
		}
	}
	for q in 0 .. 2 * r.nc + 3 {
		out[r.sums + q] = all * if q >= 2 * r.nc { scale } else { 1.0 }
	}
	return out
}

// between is a state at a time in this stretch, by the cubic through the two points
// either side of it and how fast each was going, and the vessels near then.
fn (r Motion) between(t f64) ([]f64, []flash.FlashResult) {
	mut k := 0
	for k < r.ts.len - 1 && r.ts[k + 1] <= t {
		k++
	}
	if k == r.ts.len - 1 || r.ts[k] == t {
		return r.ys[k].clone(), r.nears[k]
	}
	h := r.ts[k + 1] - r.ts[k]
	s := (t - r.ts[k]) / h
	a := (1.0 + 2.0 * s) * (1.0 - s) * (1.0 - s)
	b := s * (1.0 - s) * (1.0 - s) * h
	c := s * s * (3.0 - 2.0 * s)
	d := s * s * (s - 1.0) * h
	y0, y1, f0, f1 := r.ys[k], r.ys[k + 1], r.fs[k], r.fs[k + 1]
	return []f64{len: r.states, init: a * y0[index] + b * f0[index] + c * y1[index] + d * f1[index]}, r.nears[if s < 0.5 {
		k
	} else {
		k + 1
	}]
}

// keep adds the flowsheet at a time to the result.
fn (mut r Motion) keep(t f64, mut out Result, mut span Spans) ! {
	y, near := r.between(t)
	r.near = near.clone()
	x := r.instant(t, y, false)!
	sol := r.passing.solution()
	if out.times.len == 0 {
		for name in r.l.sheet.stream_names() {
			out.streams << StreamRun{
				name: name
			}
		}
		for v in r.vessels {
			out.vessels << VesselRun{
				name: v.name
				unit: v.unit
			}
		}
		for k, p in r.net.paths {
			if p.setter == .valve {
				s := opened(r.l.sheet.units[p.valve].unit) or { flowsheet.Sizing{} }
				out.valves << ValveRun{
					name:  r.l.sheet.units[p.valve].unit.name
					kv:    if s.kv > 0.0 { s.kv } else { 10.0 * r.sizes[k] }
					sized: s.kv == 0.0
				}
			}
		}
		for loop in r.loops {
			out.controllers << ControllerRun{
				plan: loop.plan
			}
		}
		for u in sol.units {
			for e in u.energy {
				out.energies << EnergyRun{
					unit: u.name
					name: e.name
				}
			}
		}
		for o in out.plan.record {
			out.records << RecordRun{
				name: o.name
				unit: o.unit
			}
		}
	}
	out.times << t
	for mut s in out.streams {
		at := sol.streams[s.name]
		s.t << at.t
		s.p << at.p
		s.flow << at.total()
		s.beta << at.beta
		s.flows << at.flows.clone()
	}
	for k, mut v in out.vessels {
		now := x.now[k]
		v.t << now.r.t
		v.p << now.r.p
		v.level << now.level
		v.amount << now.total
		v.n << now.n.clone()
		v.phases << now.r.phases.len
		mut gas := 0.0
		for ph in now.r.phases {
			if ph.label == .vapor {
				gas += ph.fraction * now.total * ph.state.v
			}
		}
		v.vapour << gas
		for e in sol.units[v.unit].energy {
			v.duty << e.rate
		}
	}
	mut at := 0
	for k, p in r.net.paths {
		if p.setter == .valve {
			out.valves[at].opening << x.opening[k]
			out.valves[at].flow << x.flows[k]
			out.valves[at].choked << x.choked[k]
			at++
		}
		if x.starved[k] {
			v := r.vessels[p.vessel]
			port := r.l.sheet.units[v.unit].unit.outlet_ports()[p.port]
			what := if port == 'vapour' { 'vapour' } else { 'liquid' }
			span.add("${v.name}'s ${what} has all but run out, so ${p.name} flows less than it's set to", t)
		}
	}
	for k, mut c in out.controllers {
		c.reading << x.reading[k]
		c.set_point << x.point[k]
		c.output << x.output[k]
		c.limited << x.limited[k]
	}
	mut e := 0
	for u in sol.units {
		for q in u.energy {
			out.energies[e].rate << q.rate
			e++
		}
	}
	for k, known in r.passing.values(out.plan.record.map(it.expr)) {
		out.records[k].value << known.value
		if known.why != '' {
			out.records[k].why = known.why
		}
	}
}

// closes is how far a run's balances are from closing.
fn (r Motion) closes(held0 []f64, energy0 f64, end []Now, y []f64, first []Now) Closure {
	held1, energy1 := r.held(end)
	came := y[r.sums..r.sums + r.nc].clone()
	went := y[r.sums + r.nc..r.sums + 2 * r.nc].clone()
	at := r.sums + 2 * r.nc
	heat := y[at + 2]
	mut gap := []f64{len: r.nc}
	mut all := 0.0
	// With what reactions make, an energy over a base for each component closes only
	// with the base put back.
	mut energy := energy1 - energy0 - (y[at] - y[at + 1]) - heat
	for i in 0 .. r.nc {
		gap[i] = held1[i] - held0[i] - (came[i] - went[i])
		energy += gap[i] * r.base[i]
		all += math.max(held0[i], held1[i]) + math.abs(came[i]) + math.abs(went[i])
	}
	mut rows := [][]f64{}
	for v in r.vessels {
		u := r.l.sheet.units[v.unit].unit
		rows = elements(u) or { continue }
		break
	}
	// A yield reactor keeps its mass alone. What the others' reactions keep is their atoms,
	// whose mass is its components' to the molar masses' own digits.
	mut mass := [][]f64{}
	for u in r.passing.solution().units {
		if u.yields != none {
			mass = u.conserved.clone()
		} else if rows.len == 0 {
			rows = u.conserved.clone()
		}
	}
	mut loose := 0.0
	if mass.len > 0 {
		loose = if rows.len > 0 { r.l.context.mass_defect() } else { 0.0 }
		rows = mass.clone()
	}
	mut worst := 0.0
	if rows.len == 0 {
		for x in gap {
			worst = math.max(worst, math.abs(x))
		}
	} else {
		for row in rows {
			worst = math.max(worst, math.abs(dot(row, gap)))
		}
	}
	return Closure{
		before:    held0
		after:     held1
		came:      came
		went:      went
		heat:      heat
		component: math.max(worst / all - loose, 0.0)
		energy:    math.abs(energy) / (all * math.max(heat_scale(first), heat_scale(end)))
	}
}

// Spans are things that go on for part of a run, from when to when.
struct Spans {
mut:
	what []string
	from []f64
	to   []f64
}

fn (mut s Spans) add(what string, t f64) {
	k := s.what.index(what)
	if k < 0 {
		s.what << what
		s.from << t
		s.to << t
		return
	}
	s.to[k] = t
}

fn (s Spans) said() []string {
	mut out := []string{}
	for k, what in s.what {
		out << '${what}, from ${s.from[k]:.6g} to ${s.to[k]:.6g} s'
	}
	return out
}
