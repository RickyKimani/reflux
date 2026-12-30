module flowsheet

import math
import numeric
import quantity
import thermo

// Solving closed loops (M16's D6). A loop's stream carries what its [loop] says, and
// the pressure and enthalpy it leaves with are the ones it comes back with. That's two
// equations and two unknowns for a loop, whatever is in it, and Newton's method on the
// units' own derivatives closes them together with any recycles inside the loop and any
// specs, from a first guess the units themselves give (loops.v).
//
// Two equations needn't have one answer. Where every unit says by how much it changes
// the pressure and none says what it is, any pressure comes back as it left; and where
// every heat is given, any temperature does. So each answer is asked how firmly the loop
// holds it, and one that anything else would do as well as is refused.

// open_below is the least a loop's equations may hold its stream by (Firm): under it
// rounding would choose the answer. A tear that's met to 1e-9 of RT is held to 1e-5 of
// it there. loose_below is where a loop that couldn't be solved is likely so for that.
const open_below = 1e-4
const loose_below = 1e-2

// Firm is how firmly a block's loops hold their streams: the least their equations move,
// over all the ways their pressures and enthalpies can move by one part, each a part of P
// or of RT, with everything else in the block following. A loop that sets both holds
// them by about 1, and one that leaves something open by 0. Which moves so is the loop's
// place in the flowsheet's list, and its pressure or its enthalpy.
struct Firm {
	least    f64 = 1.0
	loop     int
	pressure bool
}

// given is what a stream carries, if it's a closed loop's.
fn (s Solver) given(name string) ?[]f64 {
	for x in s.sheet.loops {
		if x.stream == name {
			return x.flows
		}
	}
	return none
}

// hold_loops puts what goes round back to what's given, which a pass brings back to
// rounding, or a spec has changed.
fn (mut s Solver) hold_loops() ! {
	for i in s.block.loops {
		x := s.sheet.loops[i]
		now := s.streams[x.stream]
		if now.flows != x.flows {
			s.streams[x.stream] = carrying(s.stream_fluid(x.stream), now, x.flows)!
		}
	}
}

// carrying is a stream at its P and enthalpy with other flows: the same state where only
// how much there is has changed.
fn carrying(fl thermo.Fluid, s Stream, flows []f64) !Stream {
	total := numeric.sum(flows)
	for i, n in flows {
		if !(math.abs(n - s.result.z[i] * total) <= round_off * total) {
			return feed_ph_from(fl, flows, s.p, s.h, s.t)!
		}
	}
	return Stream{
		...s
		flows: flows.clone()
	}
}

// begin_net gives a tear of a closed loop its first value: a neighbour's answer, a
// recycle's own estimate, or the guess in hand.
fn (mut s Solver) begin_net(name string, net Net) ! {
	x := s.sheet.loops[net.loop]
	fl := s.stream_fluid(name)
	if s.guess < 0 {
		if near := s.warm_tear(name) {
			s.streams[name] = if name == x.stream { carrying(fl, near, x.flows)! } else { near }
			return
		}
	}
	if name != x.stream {
		if e := s.params.estimates[name] {
			s.streams[name] = e
			return
		}
	}
	all := s.sheet.guesses(if name == x.stream { x } else { Loop{ stream: name } }, net)
	g := all[math.max(0, math.min(s.guess, all.len - 1))]
	s.streams[name] = g.stream(fl, x.flows) or {
		return FlowsheetError{
			kind:   .no_convergence
			reason: '${name} has no state at ${g.said()}'
		}
	}
}

// said is a guess, for a message.
fn (g Guess) said() string {
	at := if t := g.t {
		quantity.said(t, .temperature)
	} else {
		'a vapour fraction of ${g.beta or { 0.0 }}'
	}
	return '${at} and ${quantity.said(g.p, .pressure)}'
}

// with_loops solves a block that has closed loops, with its specs. Where Newton can't
// meet the specs as it closes the loops, their values are looked for around them, the
// loops closed at each.
fn (mut s Solver) with_loops(b Block) ! {
	s.block = b
	s.rows = [][]f64{}
	s.spec_rows = [][]f64{}
	s.inner_started = false
	s.closed_once = false
	s.method = .newton
	if b.specs.len == 0 {
		s.from_guesses() or { return s.failed(err) }
		s.keep_history()
		s.add_gap()
		return
	}
	s.warm_values()
	s.specs_and_loops(b) or {
		at_once := err
		if s.stopped || is_unit_failure(err) {
			return s.failed(err)
		}
		l := s.file or { return err }
		for k in b.specs {
			s.values[k] = l.specs[k].input.value
		}
		s.warm_values()
		s.around_loops(b) or {
			// A loop that's open but for its specs says so here, and it's Newton on them
			// all that should have closed it.
			return s.failed(if is_loops_own(err) { at_once } else { err })
		}
		s.solved_by = 'nested'
	}
	s.keep_history()
	s.add_gap()
}

// specs_and_loops meets a block's specs as it closes its loops, by Newton's method on
// all of it at once.
fn (mut s Solver) specs_and_loops(b Block) ! {
	s.apply()!
	s.guess = s.first_guess()
	s.begin(b)!
	s.from_start(true)!
}

// around_loops looks for the specs' values with the loops closed at each.
fn (mut s Solver) around_loops(b Block) ! {
	if b.specs.len == 1 {
		s.spec_where_it_closes(b.specs[0])!
	} else {
		s.spec_broyden()!
	}
}

// close_again closes the block's loops at its specs' values as they are now, from where
// they were last closed, or else afresh.
fn (mut s Solver) close_again() ! {
	if s.inner_started {
		s.inner_started = false
		if _ := s.newton_from_here(s.params.max_iterations) {
			s.inner_started = true
			return
		} else {
			if s.stopped || is_unit_failure(err) {
				return err
			}
		}
	}
	s.from_guesses()!
	s.inner_started = true
	s.closed_once = true
}

// first_guess is a neighbour's answer, −1, where the solve starts from one, or else the
// first of the units' own.
fn (s Solver) first_guess() int {
	return if s.start == none { 0 } else { -1 }
}

// from_guesses closes the block's loops from the first start that reaches an answer: a
// neighbour's, then each guess the units give, or the likeliest alone once they've closed
// at another of a spec's values. What's wrong with a loop itself is so from any; a unit
// that can't do what it's asked may be able to from the next, and if none can, what the
// likeliest came to is what's said.
fn (mut s Solver) from_guesses() ! {
	mut most := 1
	for net in s.nets {
		if net.loop in s.block.loops && !s.closed_once {
			most = math.max(most, s.sheet.guesses(s.sheet.loops[net.loop], net).len)
		}
	}
	mut failures := []IError{}
	for k in s.first_guess() .. most {
		s.guess = k
		s.firm = Firm{}
		tried := s.rows.clone()
		s.begin(s.block) or {
			failures << err
			continue
		}
		s.rows = tried
		s.from_start(false) or {
			if s.stopped || is_unit_failure(err) || is_loops_own(err) {
				return err
			}
			if s.firm.least < loose_below {
				return s.left_open(s.firm)
			}
			failures << err
			continue
		}
		return
	}
	return s.no_way_round(failures[0])
}

// spec_where_it_closes meets one spec around the block's loops, by Brent's method. Some
// of its range may have no closed loop in it, a refrigerant too little for its duty say,
// so its bounds needn't be ones that can be calculated. It's walked each way from where
// it starts, each try begun from the last, and what lies between a value whose loop
// closes and one whose doesn't is halved, until the target is bracketed.
fn (mut s Solver) spec_where_it_closes(k int) ! {
	l := s.file or { return }
	spec := l.specs[k]
	s.samples = []Sample{}
	root := SpecRoot{
		s: &s
		k: k
	}
	start := s.values[k]
	mut failures := []IError{}
	root.at(start) or {
		if s.stopped {
			return err
		}
		failures << err
	}
	for end in [spec.hi, spec.lo] {
		mut last := start
		for i in 1 .. 5 {
			if s.bracket() != none {
				break
			}
			v := if i == 4 { end } else { start + (end - start) * f64(i) / 4.0 }
			if _ := root.at(v) {
				last = v
				continue
			} else {
				if s.stopped {
					return err
				}
				failures << err
			}
			if s.samples.len == 0 {
				continue // nothing closes yet
			}
			mut beyond := v
			for _ in 0 .. 10 {
				mid := 0.5 * (last + beyond)
				if _ := root.at(mid) {
					last = mid
				} else {
					beyond = mid
				}
				if s.stopped || s.bracket() != none {
					break
				}
			}
			break
		}
	}
	if s.samples.len == 0 {
		return failures[0]
	}
	bracket := s.bracket() or {
		why := s.out_of_reach(spec)
		if failures.len == 0 || why !is FlowsheetError {
			return why
		}
		e := why as FlowsheetError
		return FlowsheetError{
			...e
			reason: "${e.reason}; in the rest of its range the loop can't be closed: ${failures.last().msg().all_after('flowsheet: ')}"
		}
	}
	s.brent_in(root, spec, bracket[0], bracket[1])!
}

// firmness is how firmly the block's loops hold their streams, from the derivatives of
// its equations by its own unknowns, both scaled (square). With J those, the part of J⁻¹
// between the loops' pressures and enthalpies is the inverse of what they do to each
// other with all else following, so the least that does is one over its largest singular
// value, and which way is that one's vector.
fn (s Solver) firmness(jac []f64, size int) Firm {
	n := s.nc + 2
	mut at, mut whose := []int{}, []int{}
	for t, name in s.block.tears {
		for i in s.block.loops {
			if s.sheet.loops[i].stream == name {
				at << [t * n + s.nc, t * n + s.nc + 1]
				whose << i
			}
		}
	}
	lu := numeric.lu_factor(jac, size) or {
		// Singular: moved off that by a hair, it gives the way that's open by far the most.
		mut by := 1.0
		for x in jac {
			by = math.max(by, math.abs(x))
		}
		mut near := jac.clone()
		for q in 0 .. size {
			near[q * size + q] -= 1e-9 * by
		}
		numeric.lu_factor(near, size) or { return Firm{} }
	}
	m := at.len
	mut g := []f64{len: m * m}
	for j, q in at {
		x := lu.solve(column(size, q)) or { return Firm{} }
		for i, p in at {
			g[i * m + j] = x[p]
		}
	}
	mut v := []f64{len: m, init: 1.0}
	mut most := 0.0
	for _ in 0 .. 60 {
		u := []f64{len: m, init: along(g, v, index, m, true)}
		w := []f64{len: m, init: along(g, u, index, m, false)}
		size_u, size_w := length(u), length(w)
		if size_u == 0.0 || size_w == 0.0 {
			break
		}
		most = size_w / size_u
		v = w.map(it / size_w)
	}
	if !(most > 0.0) {
		return Firm{}
	}
	mut top := 0
	for i in 0 .. m {
		if math.abs(v[i]) > math.abs(v[top]) {
			top = i
		}
	}
	return Firm{
		least:    1.0 / most
		loop:     whose[top / 2]
		pressure: top % 2 == 0
	}
}

// along is one entry of g·v, or of gᵀ·v.
fn along(g []f64, v []f64, i int, m int, turned bool) f64 {
	mut sum := 0.0
	for j in 0 .. m {
		sum += v[j] * if turned { g[j * m + i] } else { g[i * m + j] }
	}
	return sum
}

fn length(v []f64) f64 {
	mut sum := 0.0
	for x in v {
		sum += x * x
	}
	return math.sqrt(sum)
}

// loops_stand checks the block's loops at an answer: that each brings back what left, to
// what the recycles inside it are open by, and that it holds its pressure and its
// enthalpy.
fn (mut s Solver) loops_stand() ! {
	b := s.block
	if b.loops.len == 0 {
		return
	}
	n := s.nc + 2
	mut open := []f64{len: s.nc}
	mut carried := 0.0
	for t, name in b.tears {
		mine := s.given(name) == none
		for i in 0 .. s.nc {
			x, g := s.x_last[t * n + i], s.g_last[t * n + i]
			carried += x
			if mine {
				open[i] += math.abs(g - x)
			}
		}
	}
	for t, name in b.tears {
		if s.given(name) == none {
			continue
		}
		for i in 0 .. s.nc {
			off := s.g_last[t * n + i] - s.x_last[t * n + i]
			if !(math.abs(off) <= open[i] + unit_tolerance * carried * f64(b.units.len)) {
				which := b.loops.filter(s.sheet.loops[it].stream == name)[0]
				what := s.fl.model.components()[i].name
				size := quantity.said(math.abs(off), .molar_flow)
				much := if off > 0.0 { 'more' } else { 'less' }
				return s.of_loop(which, '${name} comes back with ${size} ${much} ${what} than it left with: nothing may be made or taken in a closed loop')
			}
		}
	}
	scale := s.tear_scales()
	width := if s.joint { s.spec_widths(b) } else { []f64{} }
	firm := s.firmness(s.newton_matrix(scale, width)!, scale.len + width.len)
	if firm.least < open_below {
		return s.left_open(firm)
	}
}

// left_open refuses a loop that leaves its pressure or its temperature open, with what
// would settle it.
fn (s Solver) left_open(firm Firm) IError {
	names := s.units_round(firm.loop)
	return s.of_loop(firm.loop, if firm.pressure {
		'nothing sets the pressure in the closed loop of ${names}: each unit there says only by how much it changes it. Give one the pressure it leaves at, its outlet_P'
	} else {
		'nothing sets the temperature in the closed loop of ${names}: with every heat in it given, it could run at any. Give one heater the temperature or the vapour fraction it leaves at instead'
	})
}

// units_round names a loop's units.
fn (s Solver) units_round(loop int) string {
	for net in s.nets {
		if net.loop == loop {
			return net.units.map(s.sheet.units[it].unit.name).join(', ')
		}
	}
	return ''
}

// of_loop is what's wrong with a loop itself, at its table.
fn (s Solver) of_loop(which int, reason string) IError {
	x := s.sheet.loops[which]
	return bad_loop(x.line, x.name, reason)
}

// is_loops_own is whether what's wrong is with a loop itself, which no start gets round.
fn is_loops_own(err IError) bool {
	return err is FlowsheetError && err.kind == .bad_flowsheet && err.key.starts_with('loop.')
}

// no_way_round is why the loops couldn't be closed: what stopped the first try. A unit
// asked for what it can't do says so itself; anything else may be the guess's doing.
fn (s Solver) no_way_round(why IError) IError {
	if why !is FlowsheetError {
		return why
	}
	e := why as FlowsheetError
	if e.kind !in [.flash_failed, .no_convergence] {
		return why
	}
	names := s.block.loops.map(s.sheet.loops[it].name).join(' and ')
	elsewhere := if s.block.tears.len > s.block.loops.len {
		', or a stream that all of it goes through to know it by,'
	} else {
		','
	}
	return FlowsheetError{
		...e
		reason: '${e.reason} (on the way round the closed loop ${names}: if there is an answer, a first guess in its [loop], a T and a P${elsewhere} may reach it)'
	}
}

// LoopResult is a closed loop as solved: what goes round it, the state it's in at its
// stream, and the heat and work it takes on its way, which add up to nothing.
pub struct LoopResult {
pub:
	name   string
	stream string
	flow   f64 // mol/s
	t      f64 // K
	p      f64 // Pa
	beta   f64
	energy []LoopEnergy
	sum    f64 // W, all of energy: nothing, to what its answer was closed to
}

// LoopEnergy is a rate of heat or work into what goes round a loop, W: a unit's energy
// stream, or the heat an exchanger's other side gives it.
pub struct LoopEnergy {
pub:
	unit string
	name string
	rate f64
}

// loop_results is each loop as solved, its heat and work checked to add up to nothing: to
// what its streams were closed to, and its units to their own balances.
fn (s Solver) loop_results() ![]LoopResult {
	mut out := []LoopResult{}
	for i, x in s.sheet.loops {
		net := s.nets.filter(it.loop == i)[0] or { continue }
		mut energy := []LoopEnergy{}
		mut open := 0.0
		for u in net.units {
			p, r := s.sheet.units[u], s.runs[u]
			_, power := r.scales()
			open += (r.balance().energy + unit_tolerance) * power
			if p.unit is Paths {
				energy << LoopEnergy{r.name, 'duty', heat_into(p, r, net.streams)}
			} else {
				energy << r.energy.map(LoopEnergy{r.name, it.name, it.rate})
			}
		}
		for name in net.streams {
			open += s.gap_of[name]
			if jump := s.jumps[name] {
				// Taken up in another model (M7's D16).
				energy << LoopEnergy{s.sheet.units[s.takers[name]].unit.name, 'model', jump}
			}
		}
		mut sum := 0.0
		for e in energy {
			sum += e.rate
		}
		if !(math.abs(sum) <= open) {
			return FlowsheetError{
				kind:    .unbalanced
				reason:  'the heat and work round the closed loop ${x.name} add up to ${quantity.said(sum, .power)}, with ${quantity.said(open, .power)} left open by its streams and its units'
				line:    x.line
				key:     'loop.${x.name}'
				history: s.history
			}
		}
		at := s.streams[x.stream]
		out << LoopResult{
			name:   x.name
			stream: x.stream
			flow:   x.total()
			t:      at.t
			p:      at.p
			beta:   at.beta
			energy: energy
			sum:    sum
		}
	}
	return out
}

// heat_into is the heat a unit gives those of its streams that are in a loop, W.
fn heat_into(p Placed, r UnitResult, streams []string) f64 {
	mut q := 0.0
	for k, name in p.outlets {
		if name in streams {
			q += r.outlets[k].total() * r.outlets[k].h
		}
	}
	for k, name in p.inlets {
		if name in streams {
			q -= r.inlets[k].total() * r.inlets[k].h
		}
	}
	return q
}
