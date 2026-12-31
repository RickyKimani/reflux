module columns

import flash
import flowsheet
import math
import quantity
import thermo

// The extractor (M16's D14): stages in a row, each of two liquids in balance. The feed
// enters stage 1 and the solvent the last, and they go past each other: what's left of the
// feed, the raffinate, leaves the last stage, and the solvent with what it has taken, the
// extract, leaves stage 1.
//
// A stage of it is a column's with a second liquid for its vapour, so its equations, their
// Jacobian, the matrix's solution and the check from scratch are the columns' (mesh.v,
// newton.v, check.v), with no condenser, no reboiler and nothing to specify. What's its own
// is where it starts and how it steps, and what goes wrong: a stage whose two liquids would
// mix has no answer, and near one Newton can find the trivial one, both its liquids alike,
// which the check refuses.

// Extractor is an extractor in a flowsheet.
pub struct Extractor {
pub:
	name   string
	stages int
	// t is the T every stage is held at, K, by whatever heat that takes, or 0 for stages
	// with no heat added.
	t    f64
	p    f64  // Pa, or 0 for the lower of its inlets'
	past bool // a stand-in's (stand_in): the feed and the solvent leave as they came
}

// ExtractorParams are an extractor's specification.
@[params]
pub struct ExtractorParams {
pub:
	stages int @[required]
	t      f64
	p      f64
}

// new_extractor is an extractor with its specification.
pub fn new_extractor(name string, params ExtractorParams) !Extractor {
	x := Extractor{
		name:   name
		stages: params.stages
		t:      params.t
		p:      params.p
	}
	if params.stages < 1 {
		return x.refused('an extractor needs at least one stage, not ${params.stages}')
	}
	if !(params.t >= 0.0) || !math.is_finite(params.t) {
		return x.refused("its stages' temperature is ${quantity.said(params.t, .temperature)}")
	}
	if !(params.p >= 0.0) || !math.is_finite(params.p) {
		return x.refused('its pressure is ${quantity.said(params.p, .pressure)}')
	}
	return x
}

// inlet_ports are feed, which enters stage 1, and solvent, the last.
pub fn (x Extractor) inlet_ports() []string {
	return ['feed', 'solvent']
}

// outlet_ports are raffinate, which leaves the last stage, and extract, stage 1.
pub fn (x Extractor) outlet_ports() []string {
	return ['raffinate', 'extract']
}

// energy_ports is the heat that holds its T, if it's held (flowsheet.Energies).
pub fn (x Extractor) energy_ports() []string {
	return if x.t > 0.0 { ['duty'] } else { []string{} }
}

// column is its stages as this module solves them: the raffinate for the liquid, and the
// extract for the vapour.
fn (x Extractor) column(fl thermo.Fluid, inlets []flowsheet.Stream) !Column {
	b := flowsheet.blend(x.name, fl, inlets, 2)!
	p := b.outlet_pressure(x.name, x.p)!
	mut feeds := []Feed{cap: 2}
	for k, port in x.inlet_ports() {
		s := inlets[k]
		if s.total() == 0.0 {
			return x.refused('its ${port} has no flow')
		}
		feeds << Feed{
			name:  port
			stage: if k == 0 { 1 } else { x.stages }
			flows: s.flows
			h:     s.h * s.total()
			p:     s.p
		}
	}
	return new_column(fl, Config{
		stages:    x.stages
		condenser: .none
		reboiler:  .none
		feeds:     feeds
		pressure:  Pressure{
			top: p
		}
		up:        .liquid
		held:      x.t
	}) or { return x.refused(err.msg()) }
}

// solvent_like is how much more like the solvent than the feed a liquid of these flows is:
// its mole fractions along the way from the one's to the other's. Of two liquids, the
// extract is the one that has more of it, whichever is the denser.
fn (col &Column) solvent_like(flows []f64) f64 {
	feed, solvent := col.config.feeds[0].flows, col.config.feeds[1].flows
	f, s, total := sum(feed), sum(solvent), sum(flows)
	mut out := 0.0
	for k, i in col.active {
		out += (solvent[i] / s - feed[i] / f) * flows[k] / total
	}
	return out
}

// Together is what the feed and the solvent make, all mixed at the extractor's T, or with
// no heat added: the T that comes to, and its two liquids, the extract first, if they're
// what it is.
struct Together {
	t       f64     // K
	liquids [][]f64 // mol/s, of the active components
	boils   bool    // there's vapour in it
}

// together is that, with this many times its solvent.
fn (col &Column) together(solvent f64) !Together {
	mut z := []f64{len: col.nc}
	mut h := 0.0
	for q, f in col.config.feeds {
		by := if q == 1 { solvent } else { 1.0 }
		for i, n in f.flows {
			z[i] += by * n
		}
		h += by * f.h
	}
	total := sum(z)
	r := if col.config.held > 0.0 {
		flash.pt(col.fluid.model, col.config.held, col.p[0], z)!
	} else {
		flash.ph(col.fluid, col.p[0], h / total, z)!
	}
	if r.phases.any(it.label == .vapor) || r.phases.len != 2 {
		return Together{
			t:     r.t
			boils: r.phases.any(it.label == .vapor)
		}
	}
	mut liquids := [][]f64{len: 2}
	for q, ph in r.phases {
		liquids[q] = col.active.map(total * ph.fraction * ph.state.n[it])
	}
	if col.solvent_like(liquids[0]) < col.solvent_like(liquids[1]) {
		liquids = [liquids[1], liquids[0]]
	}
	return Together{
		t:       r.t
		liquids: liquids
	}
}

// start_together is every stage those two liquids.
fn (col &Column) start_together(w Together) []f64 {
	mut x := []f64{len: col.nvar}
	for j in 0 .. col.n {
		for k in 0 .. col.c {
			x[col.v_at(j, k)] = w.liquids[0][k]
			x[col.l_at(j, k)] = w.liquids[1][k]
		}
		x[col.t_at(j)] = w.t
	}
	return x
}

// Solved is an extractor's stages, solved.
struct Solved {
	sol  Solution
	from string
}

// solvents are the amounts of solvent, over its own, tried in turn for an easier answer.
const solvents = [2.0, 4.0, 8.0, 16.0]

// solve is Newton's from the two liquids all of it makes together. Those are one stage's
// answer. More stages have none where there aren't two such liquids: as they come to one, so
// does the last stage, its raffinate gone, or the first, its extract. Near there Newton may
// not find an answer from so far off, so it's led to it from the one for more solvent, at
// the T they come to together; then the heat is balanced. On the way a stage's two liquids
// may become one while the whole still has two, for the feed's end gathers what's taken out;
// and then there's no answer either.
fn (x Extractor) solve(col &Column) !Solved {
	whole := col.together(1.0) or {
		return x.failed("whether its feed and solvent together come to two liquids can't be told: ${err.msg()}")
	}
	if whole.liquids.len == 0 {
		return x.failed(col.one_liquid(whole))
	}
	first := col.extracted(col.start_together(whole)) or {
		why := err.msg()
		at_t := new_column(col.fluid, Config{
			...col.config
			held: whole.t
		})!
		for much in solvents {
			near, steps := at_t.led(much, led_steps) or {
				if err is Mixes {
					return x.failed(err.msg())
				}
				continue
			}
			sol := col.extracted(near) or { continue }
			return Solved{sol, 'the answer with ${quantity.figures(much, 4)} times its solvent, followed in ${steps} steps'}
		}
		return x.failed('its stages have no answer that could be found: ${why}')
	}
	return Solved{first, 'the two liquids its feed and solvent make together'}
}

// Mixes is an answer that ends on the way to an extractor's own solvent, where a stage's
// two liquids become one.
struct Mixes {
	Error
	stage   int
	solvent f64 // the solvent there, over the extractor's own
}

fn (m Mixes) msg() string {
	return "stage ${m.stage}'s two liquids would mix: they become one at about ${quantity.figures(m.solvent, 4)} times its solvent, and it needs more than that, or fewer stages"
}

// with_solvent is the same stages with this many times their solvent.
fn (col &Column) with_solvent(much f64) !Column {
	mut feeds := col.config.feeds.clone()
	feeds[1] = Feed{
		...feeds[1]
		flows: feeds[1].flows.map(it * much)
		h:     feeds[1].h * much
	}
	return new_column(col.fluid, Config{
		...col.config
		feeds: feeds
	})!
}

// led follows the answer with this many times the solvent to the one with its own, by
// steps in the solvent's logarithm, the whole way first and half as far where Newton fails,
// each from the line through the logarithms of the last two answers. With it come the steps
// that were tried. An answer with a stage's two liquids alike, or the wrong way round, is
// past where they became one, and isn't followed. A way of more than this many steps is
// given up.
fn (col &Column) led(much f64, most int) !([]f64, int) {
	easy := col.with_solvent(much)!
	whole := col.together(much)!
	if whole.liquids.len == 0 {
		return error('one liquid')
	}
	mut last, _, _ := easy.stepped(easy.start_together(whole), led_tol, col.most())!
	mut stage, mut apart := col.nearest(last)
	if !(apart > led_alike) {
		return error('two liquids alike')
	}
	mut before := last.clone()
	mut at, mut was := math.log(much), 0.0
	mut step := -at
	mut steps := 0
	for math.abs(step) > led_least {
		if steps == most {
			return error('no way there in ${most} steps')
		}
		steps++
		next := if math.abs(step) >= math.abs(at) { 0.0 } else { at + step }
		by := if was == 0.0 { 0.0 } else { (next - at) / (at - was) }
		mut guess := last.clone()
		for q, v in last {
			guess[q] = v * math.pow(v / before[q], by)
		}
		there := col.with_solvent(math.exp(next))!
		got, _, _ := there.stepped(guess, led_tol, led_most) or {
			step = (next - at) / 2.0
			continue
		}
		nearest, by_now := col.nearest(got)
		if !(by_now > led_alike) {
			step = (next - at) / 2.0
			continue
		}
		if next == 0.0 {
			return got, steps
		}
		before, was = last.clone(), at
		last, at = got.clone(), next
		stage, apart = nearest, by_now
	}
	if apart <= led_apart {
		return Mixes{
			stage:   stage
			solvent: math.exp(at)
		}
	}
	return error('no way there')
}

// How near an answer on the way is taken, Newton's most iterations to one, the least step,
// and the most of them: the longest way known takes 23. Then how near each other a stage's two liquids are, over the solvent and the feed:
// alike, since an answer taken as loosely as these can't be told from one liquid twice, and
// near enough that an answer that goes no further ends for that.
const led_tol = 1e-8
const led_most = 8
const led_least = 1e-4
const led_steps = 100
const led_alike = 1e-4
const led_apart = 0.01

// one_liquid is why there's no answer where the feed and the solvent together aren't two
// liquids: the stage where the two would mix, and what would keep them apart.
fn (col &Column) one_liquid(whole Together) string {
	at := 'at ${quantity.said(whole.t, .temperature)} and ${quantity.said(col.p[0], .pressure)}'
	if whole.boils {
		return 'its feed and solvent together would boil ${at}, and its stages take liquids alone'
	}
	mut less, mut more := false, false
	for k in 1 .. 21 {
		much := math.pow(2.0, 0.5 * k)
		if !less {
			w := col.together(1.0 / much) or { Together{} }
			less = w.liquids.len > 0
		}
		if !more {
			w := col.together(much) or { Together{} }
			more = w.liquids.len > 0
		}
	}
	return if less {
		'stage ${col.n} would have no raffinate, since all the solvent there is dissolves all of the feed ${at}: with less solvent there would be two liquids'
	} else if more {
		'stage 1 would have no extract, since the feed dissolves all the solvent there is ${at}: with more solvent there would be two liquids'
	} else {
		'its feed and solvent mix fully ${at}, whatever there is of each, so stage 1 would have one liquid, and so would the rest'
	}
}

// Newton's most iterations from one start, and how many times over a flow may grow in one,
// or shrink.
const extractor_most = 30
const extractor_grows = 5.0

// most is those, and five more for each stage. A solvent that takes nearly all of a
// component at every stage leaves the last a part of it in 1e50, a factor of five at a time.
fn (col &Column) most() int {
	return extractor_most + 5 * col.n
}

// extracted is the stages solved from x and checked.
fn (col &Column) extracted(x0 []f64) !Solution {
	x, norms, taken := col.stepped(x0, NewtonParams{}.tol, col.most())!
	checked := col.check(x, [])!
	col.right_way(x)!
	return Solution{
		x:          x
		method:     'Newton'
		iterations: taken
		norms:      norms
		checked:    checked
		products:   col.products(x, [])
	}
}

// stepped is Newton's method from x to rows within tol, with each flow held to a factor
// of five of itself a step. The steps aren't cut back until the rows shrink, as a column's
// are (newton.v): liquids this far from ideal have rows that grow on the way to an answer,
// and a line search took 48 steps where these take 12.
fn (col &Column) stepped(x0 []f64, tol f64, most int) !([]f64, []f64, int) {
	mut x := x0.clone()
	mut w := col.work()
	mut norms := []f64{}
	for it in 0 .. most + 1 {
		f, g := col.jacobian(x, [], mut w.jac)!
		fs, gs := col.row_scales(x, [])
		worst, stage, row := col.where_worst(f, g, fs, gs)
		norms << worst
		if worst <= tol {
			return x, norms, it
		}
		if it == most {
			return SolveError{
				method:    'Newton'
				iteration: it
				residual:  worst
				stage:     stage
				row:       row
				reason:    'no convergence'
			}
		}
		dx, _ := col.step(x, [], f, g, true, mut w)!
		for q, d in dx {
			x[q] = if col.is_t(q) {
				x[q] + math.max(-10.0, math.min(d, 10.0))
			} else {
				x[q] * math.max(1.0 / extractor_grows, math.min(1.0 + d / x[q], extractor_grows))
			}
		}
	}
	return error('unreachable')
}

// nearest is the stage whose two liquids are nearest each other, and how far apart they are:
// how much more like the solvent its extract is than its raffinate, over the solvent and
// the feed. It's below 0 where they're each other's.
fn (col &Column) nearest(x []f64) (int, f64) {
	mut stage, mut least := 0, math.inf(1)
	for j in 0 .. col.n {
		l := x[col.l_at(j, 0)..col.l_at(j, 0) + col.c]
		v := x[col.v_at(j, 0)..col.v_at(j, 0) + col.c]
		apart := col.solvent_like(v) - col.solvent_like(l)
		if apart < least {
			stage, least = j + 1, apart
		}
	}
	fed := col.config.feeds.map(col.kept(it.flows))
	return stage, least / (col.solvent_like(fed[1]) - col.solvent_like(fed[0]))
}

// kept is the active components' part of a list of every component's.
fn (col &Column) kept(all []f64) []f64 {
	return col.active.map(all[it])
}

// right_way refuses an answer whose liquids are each other's: they go by which has more of
// the solvent in it.
fn (col &Column) right_way(x []f64) ! {
	stage, apart := col.nearest(x)
	if !(apart > 0.0) {
		return refused(stage, 'its raffinate has more of the solvent in it than its extract')
	}
}

// stand_in is the feed and the solvent leaving as they came (flowsheet.StandsIn): on a
// recycle's first passes there may be no solvent yet, or not enough for two liquids.
pub fn (x Extractor) stand_in(inlets []flowsheet.Stream) ?flowsheet.Unit {
	return flowsheet.Unit(Extractor{
		...x
		past: true
	})
}

// calculate solves the stages.
pub fn (x Extractor) calculate(fl thermo.Fluid, inlets []flowsheet.Stream) !flowsheet.Outcome {
	if x.past {
		return flowsheet.Outcome{
			outlets: inlets.clone()
			energy:  x.energy_ports().map(flowsheet.EnergyStream{it, 0.0})
		}
	}
	col := x.column(fl, inlets)!
	s := x.solve(col)!
	return x.outcome(col, inlets, s)
}

// calculate_from starts from the last point's answer (flowsheet.Warm, M8's D6), where the
// stages have the same variables; and where that fails, solves as calculate does.
pub fn (x Extractor) calculate_from(fl thermo.Fluid, inlets []flowsheet.Stream, last flowsheet.UnitResult) !flowsheet.Outcome {
	if r := last.extractor {
		col := x.column(fl, inlets)!
		if r.x.len == col.nvar {
			if sol := col.extracted(r.x) {
				return x.outcome(col, inlets, Solved{sol, 'the last answer'})
			}
		}
	}
	return x.calculate(fl, inlets)
}

// resume starts an extractor in a recycle from its answer in the pass before
// (flowsheet.Resumes).
pub fn (x Extractor) resume(fl thermo.Fluid, inlets []flowsheet.Stream, last flowsheet.UnitResult) !flowsheet.Outcome {
	return x.calculate_from(fl, inlets, last)
}

// outcome is a solved extractor's products, its heat and its stages.
fn (x Extractor) outcome(col Column, inlets []flowsheet.Stream, s Solved) !flowsheet.Outcome {
	fl, y := col.fluid, s.sol.x
	mut outlets := []flowsheet.Stream{cap: 2}
	for q in [1, 0] {
		p := s.sol.products[q]
		total := sum(p.flows)
		st := fl.model.phase(p.t, p.p, p.flows.map(it / total), .liquid) or {
			return x.failed(err.msg())
		}
		outlets << flowsheet.phase_stream(fl, p.flows, st)
	}
	mut energy := []flowsheet.EnergyStream{}
	if x.t > 0.0 {
		mut duty := 0.0
		for o in outlets {
			duty += o.h * o.total()
		}
		for i in inlets {
			duty -= i.h * i.total()
		}
		energy << flowsheet.EnergyStream{'duty', duty}
	}
	mut stages := []flowsheet.ExtractorStage{cap: col.n}
	for j in 0 .. col.n {
		l := y[col.l_at(j, 0)..col.l_at(j, 0) + col.c]
		v := y[col.v_at(j, 0)..col.v_at(j, 0) + col.c]
		lt, vt := sum(l), sum(v)
		mut k := []f64{len: col.nc}
		for a, i in col.active {
			k[i] = v[a] / vt / (l[a] / lt)
		}
		through := col.through(y, [], j) or { return x.failed(err.msg()) }
		stages << flowsheet.ExtractorStage{
			t:         y[col.t_at(j)]
			p:         col.p[j]
			raffinate: lt
			extract:   vt
			x:         col.full(l.map(it / lt))
			y:         col.full(v.map(it / vt))
			k:         k
			duty:      if x.t > 0.0 { through.h_out - through.h_in } else { 0.0 }
		}
	}
	mut taken, mut lost := []flowsheet.Share{}, []flowsheet.Share{}
	for i in col.active {
		feed, solvent := inlets[0].flows[i], inlets[1].flows[i]
		if feed >= solvent {
			taken << flowsheet.Share{i, outlets[1].flows[i] / (feed + solvent)}
		} else {
			lost << flowsheet.Share{i, outlets[0].flows[i] / (feed + solvent)}
		}
	}
	return flowsheet.Outcome{
		outlets:   outlets
		energy:    energy
		extractor: flowsheet.ExtractorResult{
			stages:     stages
			taken:      taken
			lost:       lost
			iterations: s.sol.iterations
			norms:      s.sol.norms
			start:      s.from
			x:          y
		}
	}
}

// exact_inputs are its T and P: its stages aren't a number that moves.
pub fn (x Extractor) exact_inputs() []string {
	return ['T', 'P']
}

// tangents is how its products and its heat move, from the matrix its stages are solved
// with, as a column's are (tangents.v).
pub fn (x Extractor) tangents(at flowsheet.Moving) !flowsheet.UnitTangents {
	answer := at.outcome.extractor or {
		return x.no_derivative('it was calculated with no answer')
	}
	m := at.m
	b := at.blended(x.p, at.input('P'))
	col, y := x.column(at.fl, at.inlets)!.with_traces(answer.x, at) or {
		return x.no_derivative(err.msg())
	}
	feed, feed_h := col.fed_moved(col.config, at)
	still := [][]f64{len: col.n, init: []f64{len: m}}
	moved := col.answered(y, [], ColumnMoves{
		m:      m
		feed:   feed
		feed_h: feed_h
		p:      [][]f64{len: col.n, init: b.t.p.clone()}
		eff:    still
		liq:    still
		vap:    still
		t_out:  []f64{len: m}
		held:   at.input('T')
	}) or { return x.no_derivative(err.msg()) }
	mut outlets := []flowsheet.Tangent{cap: 2}
	mut duty := b.t.h.map(-it)
	for k, q in [1, 0] {
		s := at.outcome.outlets[k]
		h := enthalpy_moved(at.fl, s.result.phases[0], s.total(), moved.outlets[q], moved.t[q]) or {
			return x.no_derivative(err.msg())
		}
		outlets << flowsheet.Tangent{
			...moved.outlets[q]
			h: h
		}
		for j, dh in h {
			duty[j] += dh
		}
	}
	return flowsheet.UnitTangents{
		outlets: outlets
		energy:  if x.t > 0.0 { [duty] } else { [][]f64{} }
		tied:    b.tied
	}
}

fn (x Extractor) no_derivative(reason string) IError {
	return x.failed('its derivatives: ${reason}')
}

// refused is an extractor the flowsheet can't build as given.
fn (x Extractor) refused(reason string) IError {
	return flowsheet.FlowsheetError{
		kind:   .bad_specification
		unit:   x.name
		reason: reason
	}
}

// failed is its solve failing.
fn (x Extractor) failed(reason string) IError {
	return flowsheet.FlowsheetError{
		kind:   .column_failed
		unit:   x.name
		reason: reason
	}
}

// make_extractor reads an extractor's table (format 11).
fn make_extractor(mut s flowsheet.Section) !flowsheet.Unit {
	if s.context.format < 11 {
		return s.fail('type', 'an extractor needs format 11 (M16), and this file is format ${s.context.format}',
			[])
	}
	stages := int(s.integer('stages')!)
	if stages < 1 {
		return s.fail('stages', 'an extractor needs at least one stage, not ${stages}', [])
	}
	key := s.one_of(['T', 'adiabatic'])!
	mut t := 0.0
	if key == 'T' {
		t = s.quantity('T', .temperature)!
	} else if !s.boolean('adiabatic')! && !s.lacks_key('adiabatic') {
		return s.fail('adiabatic', 'give T for stages held at a temperature, or adiabatic = true for no heat added',
			[])
	}
	return new_extractor(s.name,
		stages: stages
		t:      t
		p:      if s.has('P') { s.quantity('P', .pressure)! } else { 0.0 }
	)!
}
