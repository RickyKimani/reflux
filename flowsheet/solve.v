module flowsheet

import flash
import math
import numeric
import quantity
import thermo

// Method is how a block's tears are converged (D7).
pub enum Method {
	direct   // direct substitution: each pass starts from the last one's answer
	wegstein // bounded Wegstein, every other iteration
	broyden  // Broyden's quasi-Newton method, on all a block's tear variables
	newton   // Newton's, on the tears and the specs, by the units' own derivatives (M13)
}

// SolveParams are solve's options.
@[params]
pub struct SolveParams {
pub:
	method Method = .wegstein
	// tol is how far a tear variable may move in a pass, converged: a component
	// flow as a fraction of the stream's total, P of itself, and H of RT.
	tol            f64 = 1e-9
	max_iterations int = 100
	// tears are streams to tear, as for plan.
	tears []string
	// estimates are first values for streams, each of which is then torn.
	estimates map[string]Stream
	// work is the budget for the tear search, as for plan.
	work i64 = 200_000_000
}

// UnitResult is a unit as it was last calculated: its balance is exact to
// these inlets, which for a tear's consumer are a pass behind the tear's value
// in Solution.streams.
pub struct UnitResult {
pub:
	name      string
	inlets    []Stream
	outlets   []Stream
	energy    []EnergyStream
	conserved [][]f64 // what a unit that reacts conserves: see Outcome
	profile   ?Profile
	warnings  []string
	column    ?ColumnResult
	shortcut  ?ShortcutResult
	exchanger ?ExchangerResult
	extractor ?ExtractorResult
	pipe      ?PipeResult
	yields    ?YieldResult
	// vessel is what it holds, at an instant of a run (M13's D18).
	vessel ?VesselState
mut:
	// stand is what was calculated in its place, on the way to a recycle's answer,
	// and why it couldn't be (stand.v). No answer has one.
	stand ?Unit
	why   ?IError
}

// TearHistory is how a block's tears converged, and its specs (M8's D5).
pub struct TearHistory {
pub:
	tears []string
	// residuals has a row for each pass, with each tear's largest change as a
	// fraction of its scale.
	residuals [][]f64
	specs     []string
	// spec_residuals has a row for each evaluation of the specs: each one's
	// residual, as a fraction of its scale (SpecResult).
	spec_residuals [][]f64
	// solved_by is what finished it (M13's D10): 'direct', 'wegstein',
	// 'broyden' or 'newton'; with specs, 'brent' for one alone, or 'nested' for
	// specs met around their tears converged at each try. '' is a block that
	// failed. iterations are the steps Newton took, whichever finished it.
	solved_by  string
	iterations int
}

// Balance is how far a balance is from closing: the worst component's
// imbalance as a fraction of the flow, and the energy's as a fraction of F·RT.
// Where something reacts, the worst element's, in atoms, takes the
// component's place.
pub struct Balance {
pub:
	component f64
	energy    f64
}

// Solution is a flowsheet solved: every tear converged and every balance
// checked (D8).
pub struct Solution {
pub:
	streams  map[string]Stream
	units    []UnitResult // in the order of Flowsheet.units
	products []string
	plan     Plan
	history  []TearHistory
	balance  Balance      // of the whole flowsheet
	worst    Balance      // of the worst unit, for each balance
	specs    []SpecResult // each spec met, in the file's order (M8's D5)
	// crossings are the streams that enter a unit of another model than
	// their own, each flashed again in its consumer's (M7's D16)
	crossings []Crossing
	loops     []LoopResult // each closed loop, in the file's order (M16's D6)
}

// Crossing is a stream entering a unit of another model than the one it
// was made in (M7's D16): flashed again at its T and P in the unit's model,
// its enthalpy jumps by the two models' residual enthalpies' difference, W
// into the flowsheet, which the whole balance counts.
pub struct Crossing {
pub:
	stream string
	from   string // the model it was made in, by name: '' the flowsheet's own
	to     string // the model it enters
	jump   f64    // W
}

// How far a unit's own balances may be from closing (criterion 2), and how
// far rounding may take the whole, as a fraction of its flows.
const unit_tolerance = 1e-10
const round_off = 1e-12

// solve solves a flowsheet: each block once, in the plan's order, and a block
// with tears until they converge (D7). A tear starts from its estimate, or
// from what enters its block. Where its unit has another inlet it starts empty,
// so that the first pass is once-through. Otherwise it starts as a mixture of
// what enters the block, at its lowest pressure.
//
// Failure is a FlowsheetError, with the history so far: a unit's failure as it
// happened, .no_convergence, or .unbalanced.
pub fn (f Flowsheet) solve(fl thermo.Fluid, params SolveParams) !Solution {
	if !(params.tol > 0.0) || params.max_iterations < 1 {
		return bad_spec('', 'tol and max_iterations must be above zero')
	}
	mut named := params.tears.clone()
	for name, _ in params.estimates {
		named << name
	}
	plan := f.plan(tears: named, work: params.work)!
	return f.run(fl, params, plan, none, none, Unwatched{})
}

// solve solves the flowsheet with the file's own solver settings, and its
// specs (M8's D5), on the plan made when it was read.
pub fn (l Loaded) solve() !Solution {
	if l.specs.len == 0 {
		return l.sheet.solve(l.fluid, l.params)
	}
	return l.sheet.run(l.fluid, l.params, l.plan, l, none, Unwatched{})
}

// solve_watched is solve, with each block's passes told to w as they're
// made and w asked before each whether to stop (M14's D14). It solves on
// the plan made when the file was read, as solve does with specs; the
// answer is solve's, bit for bit.
pub fn (l Loaded) solve_watched(mut w Watcher) !Solution {
	file := if l.specs.len > 0 { ?Loaded(l) } else { none }
	return l.sheet.run(l.fluid, l.params, l.plan, file, none, w)
}

// solve_from solves the file from a neighbouring point's solution (M8's
// D6): its tears, its specs' values and its units each start from there,
// and the answer is checked as a cold one is.
pub fn (l Loaded) solve_from(start Start) !Solution {
	file := if l.specs.len > 0 { ?Loaded(l) } else { none }
	return l.sheet.run(l.fluid, l.params, l.plan, file, start, Unwatched{})
}

// solve_from_watched is solve_from, watched as solve_watched is.
pub fn (l Loaded) solve_from_watched(start Start, mut w Watcher) !Solution {
	file := if l.specs.len > 0 { ?Loaded(l) } else { none }
	return l.sheet.run(l.fluid, l.params, l.plan, file, start, w)
}

// run solves a flowsheet on a plan, with a file's specs if there are any,
// from a start if there is one.
fn (f Flowsheet) run(fl thermo.Fluid, params SolveParams, plan Plan, file ?Loaded, start ?Start, watch Watcher) !Solution {
	// A file with an open port loads with no plan (M14, the owner's notes of
	// 2026-12-23), and one with a feed no unit takes (after step 18), so its
	// own solves come here to be refused.
	f.closed()!
	f.fed()!
	if plan.blocks.len == 0 {
		f.filled()!
	}
	mut s := Solver{
		sheet:  f
		fl:     fl
		params: params
		nc:     fl.model.components().len
		runs:   []UnitResult{len: f.units.len}
		file:   file
		start:  start
		watch:  watch
		now:    file
		nets:   plan.nets
	}
	if l := file {
		// A spec remakes what it varies, so the solve has its own lists.
		s.sheet = Flowsheet{
			units: f.units.clone()
			feeds: f.feeds.clone()
			loops: f.loops.clone()
		}
		s.values = l.specs.map(it.input.value)
		s.floors = [][]f64{len: l.specs.len}
	}
	for feed in s.sheet.feeds {
		s.streams[feed.name] = feed.stream
	}
	s.join_up()
	for k, b in plan.blocks {
		watched := b.tears.len > 0 || b.specs.len > 0
		if watched {
			s.began(k, b)
		}
		s.block_of(b) or {
			if watched {
				s.watch.ended(k)
			}
			return if s.stopped { s.cancelled(err) } else { err }
		}
		if watched {
			s.watch.ended(k)
		}
	}
	return s.solution(plan)
}

// join_up notes the unit that makes each stream and the one that takes it.
fn (mut s Solver) join_up() {
	for i, p in s.sheet.units {
		for name in p.outlets {
			s.makers[name] = i
		}
		for name in p.inlets {
			s.takers[name] = i
		}
	}
}

// block_of solves one block of the plan.
fn (mut s Solver) block_of(b Block) ! {
	s.method = s.params.method
	s.newton_failed = false
	s.easy = false
	s.iterations = 0
	s.solved_by = ''
	if b.loops.len > 0 {
		s.with_loops(b)!
	} else if b.specs.len > 0 {
		s.with_specs(b)!
	} else if b.tears.len == 0 {
		s.pass(b) or { return s.with_history(err) }
	} else {
		s.converge(b)!
	}
}

// began tells the watcher a block with tears or specs is starting.
fn (mut s Solver) began(k int, b Block) {
	s.watched = k
	s.told = 0
	mut specs := []string{}
	if l := s.file {
		specs = b.specs.map(l.specs[it].name)
	}
	s.watch.began(Began{
		block: k
		units: b.units.map(s.sheet.units[it].unit.name)
		tears: b.tears.clone()
		specs: specs
	})
}

// tell tells the watcher of one evaluation of the block in hand.
fn (mut s Solver) tell(tears []f64, specs []f64) {
	s.told++
	s.watch.passed(Pass{
		block:  s.watched
		number: s.told
		tears:  tears.clone()
		specs:  specs.clone()
	})
}

// cancelled is the failure of a solve its watcher stopped, with the
// history the failure that stopped it carried.
fn (s Solver) cancelled(err IError) IError {
	mut history := s.history.clone()
	if err is FlowsheetError {
		history = err.history.clone()
	}
	return FlowsheetError{
		kind:    .cancelled
		reason:  'cancelled, after ${s.passes} passes'
		history: history
	}
}

// Solver is one solve. It's its own numeric.Equations, for Broyden.
struct Solver {
	fl     thermo.Fluid
	params SolveParams
	nc     int
	file   ?Loaded // with specs: what they vary is remade from it
	start  ?Start  // a neighbouring point's solution, to start from (M8's D6)
	nets   []Net   // the closed loops (closed.v)
mut:
	// watch hears each block's passes and may stop the solve (M14's D14):
	// watched is the block it's told of, told its evaluations so far,
	// passes every block's passes, and stopped whether it said stop.
	watch   Watcher = Unwatched{}
	watched int
	told    int
	passes  int
	stopped bool
	sheet   Flowsheet
	streams map[string]Stream
	runs    []UnitResult
	history []TearHistory
	// Each stream's unit, by name: the one that makes it, and the one that
	// takes it; and each crossing's jump, as its last pass had it (D16).
	makers map[string]int
	takers map[string]int
	jumps  map[string]f64
	// The block in hand.
	block Block
	flow  f64 // what enters it, mol/s
	rows  [][]f64
	scale []f64 // Broyden's unknowns are the tear variables over these
	fresh bool  // the tears hold their first values, not yet used
	// What the last pass started from and came to, and so what the tears of the
	// blocks so far have left open: each component's flow, and the energy.
	x_last     []f64
	g_last     []f64
	gap_flows  []f64
	gap_energy f64
	gap_of     map[string]f64 // the energy alone, by tear
	// Specs (M8's D5): each one's value now, the floor of its scale's flow
	// and T, and the block in hand's evaluations of them.
	values        []f64
	floors        [][]f64
	spec_rows     [][]f64
	samples       []Sample
	inner_started bool
	t_in          f64
	// Broyden on tears and specs together: the specs' values are base +
	// m·u, u their unknowns after the tears'.
	joint bool
	base  []f64
	m     []f64
	held  int // evaluations in a row that held a spec at a bound
	// What the block in hand is solved by: the method now, the file's until
	// Newton hands over, what finished it, and Newton's steps (M13's D10).
	method        Method
	newton_failed bool
	solved_by     string
	iterations    int
	warmed        bool // the tears began at a neighbour's answer, or a closed loop's guess
	easy          bool // a unit that can't be calculated may be stood in for
	filled        bool // one of the tears began as a stream, not empty (raised)
	// now is the file with the block in hand's specs at their values, and
	// tears_from each tear as the last pass began, for derivatives.
	now        ?Loaded
	tears_from map[string]Stream
	// Which first guess a closed loop starts from, −1 a neighbour's answer, and how
	// firmly the last of Newton's steps found it held.
	guess       int
	firm        Firm
	closed_once bool // at a value of the block's specs tried already
}

// pass calculates a block's units once, in order, unless the watcher says
// stop.
fn (mut s Solver) pass(b Block) ! {
	if s.stopped || s.watch.stop() {
		s.stopped = true
		return FlowsheetError{
			kind:   .cancelled
			reason: 'cancelled'
		}
	}
	s.passes++
	for name in b.tears {
		s.tears_from[name] = s.streams[name]
	}
	mut stood := false
	for i in b.units {
		p := s.sheet.units[i]
		inlets := s.crossed(i, p.inlets.map(s.streams[it]))!
		mut stand := ?Unit(none)
		mut refused := ?IError(none)
		o := s.calculated(i, p.unit, inlets) or {
			refusal := err
			other := s.stand_in(p.unit, inlets) or { return s.begun_empty(b, refusal) }
			got := other.calculate(s.unit_fluid(i), inlets) or { return refusal }
			stand, refused, stood = other, refusal, true
			got
		}
		if o.outlets.len != p.outlets.len {
			return bad_spec(p.unit.name, 'it gave ${o.outlets.len} outlets for ${p.outlets.len} ports')
		}
		for k, name in p.outlets {
			why := o.outlets[k].unfinite()
			if why != '' {
				return FlowsheetError{
					kind:    .flash_failed
					unit:    p.unit.name
					reason:  'outlet ${name}: ${why}'
					history: s.history
				}
			}
			s.streams[name] = o.outlets[k]
		}
		s.runs[i] = UnitResult{
			name:      p.unit.name
			inlets:    inlets
			outlets:   o.outlets
			energy:    o.energy
			conserved: o.conserved
			profile:   o.profile
			warnings:  o.warnings
			column:    o.column
			shortcut:  o.shortcut
			exchanger: o.exchanger
			extractor: o.extractor
			pipe:      o.pipe
			yields:    o.yields
			stand:     stand
			why:       refused
		}
	}
	s.easy = stood
}

// fed is the streams that enter a block from outside it, one for each inlet.
// A block begun again has its own from the last try, which don't.
fn (s Solver) fed(b Block) []string {
	mut made := []string{}
	for i in b.units {
		made << s.sheet.units[i].outlets
	}
	mut out := []string{}
	for i in b.units {
		out << s.sheet.units[i].inlets.filter(it !in made && it in s.streams)
	}
	return out
}

// begin gives a block's tears their first values.
fn (mut s Solver) begin(b Block) ! {
	mut entering := []Stream{}
	for name in s.fed(b) {
		entering << s.streams[name]
	}
	s.block = b
	s.rows = [][]f64{}
	s.warmed = b.tears.len > 0
	s.easy = b.tears.len > 0
	s.filled = false
	mut tears := b.tears.clone()
	if b.loops.len > 0 {
		for net in s.nets {
			for name in b.tears.filter(it in net.streams) {
				s.begin_net(name, net)!
				tears = tears.filter(it != name)
				s.filled = true
			}
		}
		s.flow, s.t_in = s.entering(b)
		if tears.len == 0 {
			return
		}
	}
	mix := blend('', s.fl, entering, entering.len)!
	if b.loops.len == 0 {
		s.flow = mix.total
	}
	for name in tears {
		// A tear starts in the model of the unit that makes it (D16).
		fl := s.stream_fluid(name)
		r := flash.ph(fl, mix.p, mix.enthalpy / mix.total, mix.flows, estimate: mix.t) or {
			return flash_failed('', err)
		}
		full := of_flash(fl, mix.flows, r)
		empty := Stream{
			...full
			flows: []f64{len: s.nc}
		}
		s.streams[name] = s.warm_tear(name) or {
			s.warmed = false
			s.params.estimates[name] or {
				inlets := s.sheet.units.filter(name in it.inlets)[0].inlets
				if inlets.any(it !in b.tears) { empty } else { full }
			}
		}
		s.filled = s.filled || s.streams[name].total() > 0.0
	}
}

// converge iterates a block until its tears settle.
fn (mut s Solver) converge(b Block) ! {
	if s.method == .newton {
		s.newton_block(b) or { return s.failed(err) }
	} else {
		s.begin(b)!
		if s.method == .broyden {
			s.by_broyden(s.params.max_iterations) or { return s.failed(err) }
		} else {
			s.by_substitution() or { return s.failed(err) }
		}
	}
	s.keep_history()
	s.add_gap()
}

// add_gap counts what a converged block's tears left open: the balance of the
// whole can't close better than the difference between the last pass's start
// and its end, and it should close to that.
fn (mut s Solver) add_gap() {
	n := s.nc + 2
	if s.gap_flows.len == 0 {
		s.gap_flows = []f64{len: s.nc}
	}
	for t in 0 .. s.block.tears.len {
		mut flow_x, mut flow_g := 0.0, 0.0
		for i in 0 .. s.nc {
			flow_x += s.x_last[t * n + i]
			flow_g += s.g_last[t * n + i]
			s.gap_flows[i] += math.abs(s.g_last[t * n + i] - s.x_last[t * n + i])
		}
		gap := math.abs(flow_g * s.g_last[t * n + s.nc + 1] - flow_x * s.x_last[t * n + s.nc + 1])
		s.gap_energy += gap
		s.gap_of[s.block.tears[t]] = gap
	}
}

// failed adds the history to a failure in a block with tears, the block's own
// passes included.
fn (mut s Solver) failed(err IError) IError {
	s.keep_history()
	return s.with_history(err)
}

// with_history adds the history so far to a failure.
fn (s Solver) with_history(err IError) IError {
	if err is FlowsheetError {
		return FlowsheetError{
			kind:        err.kind
			unit:        err.unit
			reason:      err.reason
			cause:       err.cause
			history:     s.history
			line:        err.line
			key:         err.key
			suggestions: err.suggestions
		}
	}
	return err
}

fn (mut s Solver) keep_history() {
	mut names := []string{}
	if l := s.file {
		names = s.block.specs.map(l.specs[it].name)
	}
	s.history << TearHistory{
		tears:          s.block.tears
		residuals:      s.rows
		specs:          names
		spec_residuals: s.spec_rows
		solved_by:      s.solved_by
		iterations:     s.iterations
	}
}

// tear_values is the tears' variables, for each its flows, P and molar H.
fn (s Solver) tear_values() []f64 {
	mut x := []f64{cap: s.block.tears.len * (s.nc + 2)}
	for name in s.block.tears {
		t := s.streams[name]
		x << t.flows
		x << t.p
		x << t.h
	}
	return x
}

// compare writes into f how far each variable moved in a pass, as a fraction
// of its scale (D7), keeps each tear's largest in the history, and returns the
// largest of all.
fn (mut s Solver) compare(x []f64, g []f64, mut f []f64) f64 {
	n := s.nc + 2
	s.x_last = x
	s.g_last = g
	mut row := []f64{len: s.block.tears.len}
	for t, name in s.block.tears {
		c := s.streams[name]
		total := if c.total() > 0.0 { c.total() } else { s.flow }
		// What a closed loop carries is given: it's checked at the answer (loops_stand).
		for i in if s.given(name) == none { 0 } else { s.nc } .. n {
			scale := if i < s.nc {
				total
			} else if i == s.nc {
				c.p
			} else {
				thermo.r_gas * c.t
			}
			k := t * n + i
			f[k] = (g[k] - x[k]) / scale
			row[t] = math.max(row[t], math.abs(f[k]))
		}
	}
	s.rows << row
	if !s.joint {
		s.tell(row, []f64{})
	}
	mut worst := 0.0
	for r in row {
		worst = math.max(worst, r)
	}
	return worst
}

// set_tears rebuilds the tears from their variables by PH flashes, each from
// its last T (D6). An acceleration can overshoot, so a flow is held at 0. With
// no flow, a tear keeps its last state.
fn (mut s Solver) set_tears(x []f64) ! {
	n := s.nc + 2
	for t, name in s.block.tears {
		last := s.streams[name]
		v := x[t * n..(t + 1) * n]
		flows := v[..s.nc].map(math.max(it, 0.0))
		if numeric.sum(flows) == 0.0 {
			s.streams[name] = Stream{
				...last
				flows: flows
			}
			continue
		}
		fl := s.stream_fluid(name)
		r := flash.ph(fl, v[s.nc], v[s.nc + 1], flows, estimate: last.t) or {
			return FlowsheetError{
				kind:   .flash_failed
				reason: 'tear ${name}: ${err.msg()}'
				cause:  if err is flash.FlashError { err.kind } else { none }
			}
		}
		s.streams[name] = of_flash(fl, flows, r)
	}
}

// wegstein_by is Wegstein's next x, variable by variable, from each one's
// slope s through the last two passes, slopes_of's (Wegstein, Commun. ACM 1,
// 1958). q = s/(s − 1) gives
// x ← q·x + (1 − q)·g(x), held to q in [−5, 0] so that it only ever
// accelerates, and by no more than 5 times the step (D7).
fn wegstein_by(slopes []f64, x []f64, g []f64) []f64 {
	mut next := g.clone()
	for i in 0 .. x.len {
		slope := slopes[i] or { 0.0 }
		if slope == 0.0 {
			continue
		}
		q := math.max(-5.0, math.min(0.0, slope / (slope - 1.0)))
		next[i] = q * x[i] + (1.0 - q) * g[i]
	}
	return next
}

// slopes_of is each variable's slope through two passes, x0 → g0 and
// x → g, for Wegstein: 0 where x didn't move.
fn slopes_of(x0 []f64, g0 []f64, x []f64, g []f64) []f64 {
	mut out := []f64{len: x.len}
	if x0.len != x.len {
		return out
	}
	for i in 0 .. x.len {
		dx := x[i] - x0[i]
		if dx != 0.0 {
			out[i] = (g[i] - g0[i]) / dx
		}
	}
	return out
}

// by_substitution is direct substitution, with Wegstein's step every other
// iteration if that's the method, from the third. The first pass starts from a
// guess, an empty stream as like as not, and a slope through that says nothing:
// taking one almost doubled the passes on a nonlinear loop. A direct step needs
// no flash: the pass has left the tear's new value in place.
//
// Halfway through its passes, a Wegstein too slow to finish in the rest hands
// them to Newton, from where it stopped (M13's D9), and if that fails, to
// Broyden.
fn (mut s Solver) by_substitution() ! {
	first := s.rows.len
	half := s.params.max_iterations / 2
	mut f := []f64{len: s.block.tears.len * (s.nc + 2)}
	mut x0, mut g0 := []f64{}, []f64{}
	for k in 1 .. s.params.max_iterations + 1 {
		x := s.tear_values()
		s.easy = true
		s.pass(s.block)!
		g := s.tear_values()
		closed := s.compare(x, g, mut f) <= s.params.tol
		if s.filled && (closed || k == 1) && s.raised()! {
			x0, g0 = []f64{}, []f64{}
			continue
		}
		if closed {
			s.closed(if s.method == .direct { 'direct' } else { 'wegstein' })!
			return
		}
		if s.method == .wegstein && k >= 3 && k % 2 == 1 {
			s.set_tears(wegstein_by(slopes_of(x0, g0, x, g), x, g))!
		}
		if s.method == .wegstein && k == half
			&& too_slow(s.rows[first..], s.params.max_iterations, s.params.tol) {
			s.hand_over(s.params.max_iterations - k)!
			return
		}
		x0 = x.clone()
		g0 = g.clone()
	}
	return s.not_converged('the tears are still moving')
}

// hand_over finishes a block Wegstein is too slow for, in these passes: by
// Newton, or if it fails, or has already, by Broyden, from where Wegstein
// stopped.
fn (mut s Solver) hand_over(passes int) ! {
	if !s.newton_failed {
		easy := s.easy
		at := s.block.tears.map(s.streams[it])
		before := s.rows.len
		if _ := s.newton_from_here(passes) {
			return
		} else {
			if s.stopped || passes - (s.rows.len - before) < 3 {
				return err
			}
		}
		s.newton_failed = true
		s.easy = easy
		for t, name in s.block.tears {
			s.streams[name] = at[t]
		}
		s.by_broyden(passes - (s.rows.len - before))!
		return
	}
	s.by_broyden(passes)!
}

// newton_from_here is by_newton on the tears alone, true if it converged them.
fn (mut s Solver) newton_from_here(passes int) !bool {
	s.by_newton(passes, false)!
	return true
}

// too_slow is whether tears that go on closing as they did over the second half
// of these passes would still be moving at the last one allowed. Fewer than
// twenty passes say too little: a loop moves unevenly over its first few, and
// falls faster near its answer.
fn too_slow(rows [][]f64, passes int, tol f64) bool {
	if rows.len < 20 {
		return false
	}
	from := rows.len / 2
	was, now := largest(rows[from - 1]), largest(rows.last())
	rate := math.log(now / was) / f64(rows.len - from)
	return !(math.log(now) + rate * f64(passes - rows.len) <= math.log(tol))
}

fn largest(row []f64) f64 {
	mut most := 0.0
	for x in row {
		most = math.max(most, x)
	}
	return most
}

fn (s Solver) not_converged(reason string) IError {
	last := s.rows.last()
	return FlowsheetError{
		kind:   .no_convergence
		reason: 'tears ${s.block.tears.join(', ')}: ${reason} after ${s.rows.len} passes, by ${last}${s.still_stood()}'
	}
}

// by_broyden runs numeric.broyden on all the block's tear variables together,
// after one pass, for the same reason as Wegstein: its first secant through a
// guess would stay in its Jacobian. It has this many passes in all.
fn (mut s Solver) by_broyden(passes int) ! {
	before := s.rows.len
	start := s.tear_values()
	s.pass(s.block)!
	mut change := []f64{len: start.len}
	closed := s.compare(start, s.tear_values(), mut change) <= s.params.tol
	if s.filled && s.raised()! {
		s.broyden_again(passes - 1)!
		return
	}
	if closed {
		s.closed('broyden')!
		return
	}
	x := s.tear_values()
	n := s.nc + 2
	s.scale = []f64{len: x.len}
	for t in 0 .. s.block.tears.len {
		for i in 0 .. s.nc {
			s.scale[t * n + i] = s.flow
		}
		first := s.streams[s.block.tears[t]]
		s.scale[t * n + s.nc] = first.p
		s.scale[t * n + s.nc + 1] = thermo.r_gas * first.t
	}
	mut y := []f64{len: x.len}
	for i, v in x {
		y[i] = v / s.scale[i]
	}
	s.fresh = true
	numeric.broyden(mut s, y, ftol: s.params.tol, max_iter: passes - 2) or {
		if err is numeric.BroydenError {
			return s.not_converged(err.reason)
		}
		return err
	}
	if s.filled && s.raised()! {
		s.broyden_again(passes - (s.rows.len - before))!
		return
	}
	s.closed('broyden')!
}

// broyden_again begins by_broyden afresh, from tears that were raised, if there
// are passes left for it.
fn (mut s Solver) broyden_again(passes int) ! {
	if passes < 3 {
		return s.not_converged('the tears are still moving')
	}
	s.by_broyden(passes)!
}

// eval is one pass, for numeric.broyden: the tears' changes, at y. With
// specs together (M8's D5), y has each spec's unknown after the tears', and
// f each spec's residual.
fn (mut s Solver) eval(y []f64, mut f []f64) ! {
	nt := s.scale.len
	if s.fresh {
		s.fresh = false
	} else {
		mut x := []f64{len: nt}
		for i in 0 .. nt {
			x[i] = y[i] * s.scale[i]
		}
		if s.joint {
			// Pushed against a bound three times running, a target is likely out
			// of reach: every step then fails at once, Broyden stops, and the
			// nested retry's bracket says what the bounds reach.
			if s.held >= 3 {
				return error('a spec is held at its bound')
			}
			s.held = if s.set_values(y[nt..], s.base, s.m) { s.held + 1 } else { 0 }
		}
		s.set_tears(x)!
		if s.joint {
			s.apply()!
		}
	}
	x := s.tear_values()
	s.pass(s.block)!
	s.compare(x, s.tear_values(), mut f)
	if s.joint {
		mut row := []f64{}
		for j, k in s.block.specs {
			_, _, r := s.residual(k)!
			f[nt + j] = r
			row << r
		}
		s.spec_rows << row
		s.tell(s.rows.last(), row)
	}
}

// products is the streams that leave the flowsheet.
pub fn (f Flowsheet) products() []string {
	mut used := map[string]bool{}
	for p in f.units {
		for name in p.inlets {
			used[name] = true
		}
	}
	mut out := []string{}
	for p in f.units {
		for name in p.outlets {
			if name !in used {
				out << name
			}
		}
	}
	return out
}

// imbalance is the worst component's imbalance, and the energy's, from the
// streams in and out and the energy added. Given conserved rows, it's the
// worst row's instead: an element's, in atoms, where something reacts.
fn imbalance(inlets []Stream, outlets []Stream, added f64, nc int, conserved [][]f64) (f64, f64) {
	rows, energy := imbalances(inlets, outlets, added, []f64{len: nc}, conserved)
	return largest(rows), energy
}

// imbalances is each component's imbalance, or each conserved row's, and the
// energy's. made is what's made of each component on the way that nothing else accounts
// for, mol/s.
fn imbalances(inlets []Stream, outlets []Stream, added f64, made []f64, conserved [][]f64) ([]f64, f64) {
	mut comp := made.clone()
	mut energy := added
	for s in inlets {
		energy += s.total() * s.h
		for i, n in s.flows {
			comp[i] += n
		}
	}
	for s in outlets {
		energy -= s.total() * s.h
		for i, n in s.flows {
			comp[i] -= n
		}
	}
	if conserved.len == 0 {
		return comp.map(math.abs(it)), math.abs(energy)
	}
	mut rows := []f64{cap: conserved.len}
	for row in conserved {
		mut x := 0.0
		for i, c in row {
			x += c * comp[i]
		}
		rows << math.abs(x)
	}
	return rows, math.abs(energy)
}

// gaps is what the tears' gaps can move each row of imbalances by: a
// component's own, or in a conserved row every component's, each by how much
// of it the row counts. Hydrogen's has both H₂'s gap and NH₃'s.
fn gaps(flows []f64, nc int, conserved [][]f64) []f64 {
	if flows.len == 0 {
		return []f64{len: if conserved.len == 0 { nc } else { conserved.len }}
	}
	if conserved.len == 0 {
		return flows
	}
	mut rows := []f64{cap: conserved.len}
	for row in conserved {
		mut x := 0.0
		for i, c in row {
			x += math.abs(c) * flows[i]
		}
		rows << x
	}
	return rows
}

// most_atoms is the most a component counts in any conserved row, which
// rounding in one component can move a row by: 1 with none.
fn most_atoms(conserved [][]f64) f64 {
	mut most := 1.0
	for row in conserved {
		for c in row {
			most = math.max(most, math.abs(c))
		}
	}
	return most
}

// added is the sum of some energy streams.
fn added(energy []EnergyStream) f64 {
	mut q := 0.0
	for e in energy {
		q += e.rate
	}
	return q
}

// balance is how far a unit closes on the inlets it was calculated from: its
// worst component against its flow, and its energy against F·RT at its hottest
// inlet. With nothing coming in there's nothing to measure against, and solve's
// check of the whole flowsheet is what would catch such a unit making material.
pub fn (r UnitResult) balance() Balance {
	flow, power := r.scales()
	if flow == 0.0 {
		return Balance{}
	}
	comp, energy := imbalance(r.inlets, r.outlets, added(r.energy), r.inlets[0].flows.len,
		r.conserved)
	return Balance{comp / flow, energy / power}
}

// scales is what a unit's balances are measured against: the flow into it, and
// F·RT at its hottest inlet.
fn (r UnitResult) scales() (f64, f64) {
	mut flow, mut t := 0.0, 0.0
	for x in r.inlets {
		flow += x.total()
		t = math.max(t, x.t)
	}
	return flow, flow * thermo.r_gas * t
}

// unit_fluid is a unit's fluid: its model's (D16), or the flowsheet's.
fn (s Solver) unit_fluid(i int) thermo.Fluid {
	return s.sheet.units[i].fluid or { s.fl }
}

// stream_model is the model a stream is in, by name: that of the unit that
// makes it, or for a feed, that of the unit that takes it, which the file
// reads it in (D16).
fn (s Solver) stream_model(name string) string {
	if i := s.makers[name] {
		return s.sheet.units[i].model
	}
	if i := s.takers[name] {
		return s.sheet.units[i].model
	}
	return ''
}

// stream_fluid is a stream's model's fluid.
fn (s Solver) stream_fluid(name string) thermo.Fluid {
	if i := s.makers[name] {
		return s.unit_fluid(i)
	}
	if i := s.takers[name] {
		return s.unit_fluid(i)
	}
	return s.fl
}

// crossed is unit i's inlets in its own model (D16): each made in another
// model is flashed again at its T and P in the unit's, and its enthalpy's
// jump kept. An empty stream has nothing to flash, and crosses as it is.
fn (mut s Solver) crossed(i int, inlets []Stream) ![]Stream {
	p := s.sheet.units[i]
	mut out := []Stream{cap: inlets.len}
	for k, x in inlets {
		name := p.inlets[k]
		if s.stream_model(name) == p.model || x.total() == 0.0 {
			out << x
			continue
		}
		y := feed_tp(s.unit_fluid(i), x.flows, x.t, x.p) or {
			return flash_failed(p.unit.name, err)
		}
		s.jumps[name] = (y.h - x.h) * x.total()
		out << y
	}
	return out
}

// solution checks every balance and gives the answer (D8). A unit closes to
// 1e-10 on the inlets it was calculated from. The whole closes to what the
// tears left open, within what rounding and the units' own tolerance allow. A
// recycle many times the feed carries more energy than the feed does, so what
// each unit was found to be off by is allowed as well; its moles aren't, which
// it should keep to rounding.
fn (s Solver) solution(plan Plan) !Solution {
	mut worst_comp, mut worst_energy := 0.0, 0.0
	mut off_energy := 0.0
	for r in s.runs {
		b := r.balance()
		_, power := r.scales()
		off_energy += b.energy * power
		worst_comp = math.max(worst_comp, b.component)
		worst_energy = math.max(worst_energy, b.energy)
		if !(b.component <= unit_tolerance) || !(b.energy <= unit_tolerance) {
			return FlowsheetError{
				kind:    .unbalanced
				unit:    r.name
				reason:  'it closes to ${b.component} of its flow and ${b.energy} of F·RT'
				history: s.history
			}
		}
	}
	feeds := s.sheet.feeds.map(it.stream)
	products := s.sheet.products()
	outs := products.map(s.streams[it])
	mut flow := 0.0
	mut t_flow := 0.0
	for x in feeds {
		flow += x.total()
		t_flow += x.total() * x.t
	}
	for x in s.sheet.loops {
		flow += x.total()
		t_flow += x.total() * s.streams[x.stream].t
	}
	rt := thermo.r_gas * t_flow / flow
	// Where something reacts, the whole is checked on what every reactor
	// conserves, its elements: each reactor gives the same rows, the
	// elements of the file's components. A yield reactor keeps only its mass, which its
	// own balance has: to the whole, what it makes and uses is fed and drawn there.
	mut conserved := [][]f64{}
	mut made := []f64{len: s.nc}
	for r in s.runs {
		if r.yields != none {
			for x in r.outlets {
				for i, n in x.flows {
					made[i] += n
				}
			}
			for x in r.inlets {
				for i, n in x.flows {
					made[i] -= n
				}
			}
		} else if conserved.len == 0 {
			conserved = r.conserved.clone()
		}
	}
	rounding := most_atoms(conserved) * round_off * flow * f64(s.runs.len)
	open_flows := gaps(s.gap_flows, s.nc, conserved)
	open_energy := s.gap_energy + unit_tolerance * flow * rt * f64(s.runs.len) + off_energy
	mut q := 0.0
	for r in s.runs {
		q += added(r.energy)
	}
	mut crossings := []Crossing{}
	for name, jump in s.jumps {
		q += jump
		crossings << Crossing{
			stream: name
			from:   s.sheet.units[s.makers[name] or { 0 }].model
			to:     s.sheet.units[s.takers[name] or { 0 }].model
			jump:   jump
		}
	}
	comps, energy := imbalances(feeds, outs, q, made, conserved)
	for k, comp in comps {
		open_flow := open_flows[k] + rounding
		if !(comp <= open_flow) || !(energy <= open_energy) {
			return FlowsheetError{
				kind:    .unbalanced
				reason:  'the flowsheet closes to ${quantity.said(comp, .molar_flow)} and ${quantity.said(energy, .power)}, with ${quantity.said(open_flow, .molar_flow)} and ${quantity.said(open_energy, .power)} left open by its tears and its units'
				history: s.history
			}
		}
	}
	sol := Solution{
		streams:   s.streams
		units:     s.runs
		products:  products
		plan:      plan
		history:   s.history
		balance:   Balance{largest(comps) / flow, energy / (flow * rt)}
		worst:     Balance{worst_comp, worst_energy}
		crossings: crossings
		loops:     s.loop_results()!
	}
	if s.file == none {
		return sol
	}
	return Solution{
		...sol
		specs: s.spec_results(sol)!
	}
}
